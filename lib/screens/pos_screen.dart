import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../core/utils/money_formatter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/utils/cart_animation_helper.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../modules/loyalty/repository/loyalty_repository.dart';
import '../core/utils/app_logger.dart';

import '../core/providers/app_providers.dart';
import '../core/providers/permission_provider.dart';
import '../core/widgets/permission_guard.dart';
import '../modules/pos/providers/pos_providers.dart';
import '../modules/pos/repository/pos_repository.dart';
import '../modules/pos/screens/checkout_sheet.dart';
import '../core/utils/responsive.dart';
import '../core/providers/session_provider.dart';
import '../core/services/staff_service.dart' show StaffService;
import '../core/services/net_status.dart';
import '../core/utils/quantity_formatter.dart' show fmtQty;
import 'ban_screen.dart' show ManagerPinInputDialog;
import '../core/repositories/core_product_repository.dart';
import '../core/repositories/ban_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/utils/string_utils.dart';
import 'package:google_fonts/google_fonts.dart';
import '../modules/qr_order/models/qr_order_model.dart';
import '../modules/qr_order/providers/qr_order_providers.dart';
import '../modules/qr_order/widgets/qr_locked_banner.dart';
import '../modules/qr_order/widgets/qr_order_review_sheet.dart';
import '../modules/qr_order/widgets/qr_counter_queue_sheet.dart';
import '../core/utils/stagger.dart';
import '../core/utils/server_time.dart';
import 'report_screen.dart' show reportBillsDayProvider;
import 'role_manager_screen.dart' show storeRolesProvider;
import '../modules/kho/providers/kho_providers.dart' show recipeProductIdsProvider;
import '../modules/kho_chuyen_nghiep/providers/kho_chuyen_nghiep_providers.dart'
    show recipeLowStockMapProvider;
import '../modules/kho_chuyen_nghiep/repository/recipe_product_ids.dart' show locksOnOwnStock;

// Màu local
const _kNavy = Color(0xFF1E1C5E);
const _kNavyLight = Color(0xFF2D2B8A);
const _kOrange = Color(0xFFE85D20);
const _kInk = Color(0xFF1A1207);

const _kMuted = Color(0xFF9E9085);
const _kBg = Color(0xFFFAF7F2);
const _kRed = Color(0xFFC62828);
const _kBorder = Color(0xFFE0D8CC);

bool _reducePosMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
    (kIsWeb && defaultTargetPlatform == TargetPlatform.android);

/// Provider kiểm tra module Bàn có đang bật không
/// Dùng allModulesProvider — tự refresh khi module config thay đổi
final tableModuleActiveProvider = Provider<bool>((ref) {
  return ref
      .watch(allModulesProvider)
      .maybeWhen(
        data: (modules) => modules.any((m) => m.id == 'table' && m.isActive),
        orElse: () => false,
      );
});

/// Provider kiểm tra module Bếp có đang bật không (dùng trong POS)
/// Dùng allModulesProvider — tự refresh khi module config thay đổi
final posKitchenModuleActiveProvider = Provider<bool>((ref) {
  return ref
      .watch(allModulesProvider)
      .maybeWhen(
        data: (modules) => modules.any((m) => m.id == 'kitchen' && m.isActive),
        orElse: () => false,
      );
});

/// Provider kiểm tra module In Hoá Đơn có đang bật không
final billPrinterModuleActiveProvider = Provider<bool>((ref) {
  return ref
      .watch(allModulesProvider)
      .maybeWhen(
        data: (modules) =>
            modules.any((m) => m.id == 'bill_printer' && m.isActive),
        orElse: () => false,
      );
});

/// FIX: Provider cố định cho customer picker — tránh tạo StreamProvider inline trong build()
final _loyaltyCustomersForPickerProvider =
    StreamProvider.autoDispose<List<LoyaltyCustomerModel>>((ref) {
      return ref.watch(loyaltyRepositoryProvider).watchCustomers();
    });

// ─────────────────────────────────────────────────────────────────────────────
// POS SCREEN — Màn hình bán hàng chính
// ─────────────────────────────────────────────────────────────────────────────
class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

/// Quán đã có khu/bàn hệ thống "Mang đi" trong lần chạy app này — khỏi hỏi lại máy chủ mỗi lần gửi bếp.
final _takeawayReadyStores = <String>{};
final _takeawayTablesCache = <String, List<String>>{};

class _PosScreenState extends ConsumerState<PosScreen>
    with WidgetsBindingObserver {
  String _searchQuery = '';
  String _selectedCategory = 'Tất cả';
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  double _lastKeyboard = 0;
  bool _searchCollapsed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  // Nút Quay lại chỉ ẩn bàn phím, ô tìm vẫn giữ con trỏ → đóng bảng khác xong bàn phím tự bật lại.
  @override
  void didChangeMetrics() {
    final kb = View.of(context).viewInsets.bottom;
    if (_lastKeyboard > 0 && kb == 0 && _searchFocus.hasFocus) {
      _searchFocus.unfocus();
    }
    _lastKeyboard = kb;
  }

  final GlobalKey _cartKey = GlobalKey();
  int _cartPopTrigger = 0;

  Offset _getCartOffset() {
    try {
      final RenderBox? box =
          _cartKey.currentContext?.findRenderObject() as RenderBox?;
      if (box != null) {
        final position = box.localToGlobal(Offset.zero);
        return Offset(
          position.dx + box.size.width / 2,
          position.dy + box.size.height / 2,
        );
      }
    } catch (_) {}
    return Offset(MediaQuery.of(context).size.width - 50, 40);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final productsAsync = ref.watch(posProductsProvider);
    final cartIsEmpty = ref.watch(cartProvider.select((cart) => cart.isEmpty));

    // ── Desktop/Tablet: layout 2 cột ──────────────────────────────
    if (Responsive.isLargeScreen(context)) {
      return Scaffold(
        backgroundColor: _kBg,
        body: Row(
          children: [
            // Bên trái: Menu sản phẩm (~62%)
            Expanded(
              flex: 62,
              child: Column(
                children: [
                  _buildTopBar(),
                  const QrLockedBanner(),
                  _buildSearchBar(),
                  Expanded(child: _buildProductArea(productsAsync)),
                ],
              ),
            ),
            // Divider
            const VerticalDivider(
              width: 1,
              thickness: 1,
              color: Color(0xFFE0D8CC),
            ),
            // Bên phải: Giỏ hàng cố định (~38%)
            SizedBox(
              width: Responsive.isDesktop(context) ? 380 : 320,
              child: _CartPanel(isPanel: true, onSendKitchen: _openKitchenConfirm),
            ),
          ],
        ),
      );
    }

    // ── Mobile: layout đơn cột ──────────────────────────────
    return Scaffold(
      backgroundColor: _kBg,
      body: Column(
        children: [
          _buildTopBar(),
          const QrLockedBanner(),
          // Cuộn xuống thực đơn thì gập ô tìm + "Đơn gần đây" để chừa chỗ cho món (máy 360dp
          // có giỏ chỉ còn ~1/3 màn); cuộn lên hoặc đang gõ tìm thì hiện lại.
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            child: _searchCollapsed && !_searchFocus.hasFocus
                ? const SizedBox(width: double.infinity)
                : _buildSearchBar(),
          ),
          Expanded(
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: (n) {
                if (n.metrics.axis != Axis.vertical) return false;
                final d = n.scrollDelta ?? 0;
                // Gập khi kéo xuống quá 48 điểm ảnh; hiện lại khi kéo ngược lên rõ ràng hoặc về đầu.
                final collapse = d > 0 && n.metrics.pixels > 48;
                final expand = d < -6 || n.metrics.pixels <= 0;
                if ((collapse && !_searchCollapsed) ||
                    (expand && _searchCollapsed)) {
                  setState(() => _searchCollapsed = collapse);
                }
                return false;
              },
              child: productsAsync.when(
              loading: () =>
                  const Center(child: CircularProgressIndicator(color: _kNavy)),
              error: (e, st) {
                AppLogger.error('pos_screen', 'Tải danh sách món thất bại: $e', e, st);
                return const Center(
                  child: Text('Tải danh sách món thất bại. Hãy chụp lại báo chủ app.'),
                );
              },
              data: (products) {
                final prodList = (products as List).cast<ProductModel>();
                final filtered = prodList.where((p) {
                  final matchSearch =
                      _searchQuery.isEmpty ||
                      p.name.containsSearch(_searchQuery) ||
                      (p.sku?.containsSearch(_searchQuery) ?? false);
                  final matchCat =
                      _selectedCategory == 'Tất cả' ||
                      (p.category ?? '') == _selectedCategory;
                  return matchSearch && matchCat;
                }).toList();

                final categories = [
                  'Tất cả',
                  ...prodList
                      .map((p) => p.category ?? '')
                      .where((c) => c.isNotEmpty)
                      .toSet(),
                ];

                return Stack(
                  children: [
                    Column(
                      children: [
                        _buildCategoryRow(categories),
                        Expanded(
                          child: filtered.isEmpty
                              ? _buildEmptyProducts()
                              : _buildProductGrid(filtered),
                        ),
                        if (!cartIsEmpty) const SizedBox(height: 130),
                      ],
                    ),
                    if (!cartIsEmpty)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Consumer(
                          builder: (context, ref, _) {
                            return _buildCartBar(ref.watch(cartProvider));
                          },
                        ),
                      ),
                  ],
                );
              },
            ),
            ),
          ),
        ],
      ),
    );
  }

  // Helper dùng cho desktop layout
  Widget _buildProductArea(AsyncValue productsAsync) {
    return productsAsync.when(
      loading: () =>
          const Center(child: CircularProgressIndicator(color: _kNavy)),
      error: (e, st) {
        AppLogger.error('pos_screen', 'Tải danh sách món thất bại: $e', e, st);
        return const Center(
          child: Text('Tải danh sách món thất bại. Hãy chụp lại báo chủ app.'),
        );
      },
      data: (products) {
        final prodList = (products as List).cast<ProductModel>();
        final filtered = prodList.where((p) {
          final matchSearch =
              _searchQuery.isEmpty ||
              p.name.containsSearch(_searchQuery) ||
              (p.sku?.containsSearch(_searchQuery) ?? false);
          final matchCat =
              _selectedCategory == 'Tất cả' ||
              (p.category ?? '') == _selectedCategory;
          return matchSearch && matchCat;
        }).toList();

        final categories = [
          'Tất cả',
          ...prodList
              .map((p) => p.category ?? '')
              .where((c) => c.isNotEmpty)
              .toSet(),
        ];

        return Column(
          children: [
            _buildCategoryRow(categories),
            Expanded(
              child: filtered.isEmpty
                  ? _buildEmptyProducts()
                  : _buildProductGrid(filtered),
            ),
          ],
        );
      },
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // TOP BAR
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildTopBar() {
    return Consumer(
      builder: (context, ref, _) {
        final cart = ref.watch(cartProvider);
        final session = ref.watch(sessionProvider);
        final role = StaffService.canonicalRole(session?.role ?? '');
        final canEditMenu = session != null &&
            (session.isOwner || role == 'owner' || role == 'manager');
        return LayoutBuilder(
          builder: (context, constraints) {
            final isCompact = constraints.maxWidth < 500;
            return Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF1A1860), _kNavy],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Color(0x30000000),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    isCompact ? 12 : 16,
                    6,
                    isCompact ? 8 : 12,
                    isCompact ? 8 : 12,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // Title block
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Bán hàng',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: isCompact ? 18 : 22,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -0.5,
                                height: 1.1,
                              ),
                            ),
                            const SizedBox(height: 2),
                            // Đồng hồ tự chạy — trước đây chỉ cập nhật khi giỏ đổi nên đứng giờ.
                            StreamBuilder<DateTime>(
                              stream: Stream.periodic(
                                const Duration(seconds: 15),
                                (_) => DateTime.now(),
                              ),
                              initialData: DateTime.now(),
                              builder: (context, snap) {
                                // Giờ lúc dựng, không lấy snap.data: thanh trên dựng lại liên tục (thêm món, gõ
                                // tìm) làm luồng 15 giây đăng ký lại và giữ giờ cũ.
                                final now = DateTime.now();
                                final hm =
                                    '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
                                return Text(
                                  '$hm  ·  ${now.day}/${now.month}/${now.year}',
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: const Color(0x80FFFFFF),
                                    fontSize: isCompact ? 11 : 13,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: 0.3,
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),

                  // ── Đối soát: chỉ hiện (chấm đỏ) khi máy có thanh toán treo; đứng đầu nhóm nút
                  // nên lúc hiện/ẩn không làm các nút bên phải xê dịch ──
                  Consumer(
                    builder: (context, ref, _) {
                      if (ref.watch(pendingPosSaleProvider).value != true) {
                        return const SizedBox.shrink();
                      }
                      return Badge(
                        smallSize: 9,
                        child: IconButton(
                          visualDensity: isCompact
                              ? VisualDensity.compact
                              : VisualDensity.standard,
                          padding: EdgeInsets.all(isCompact ? 4 : 8),
                          constraints: isCompact
                              ? const BoxConstraints(minWidth: 36, minHeight: 36)
                              : null,
                          tooltip: 'Đối soát thanh toán bị gián đoạn',
                          icon: Icon(
                            Icons.restore,
                            color: Colors.white,
                            size: isCompact ? 20 : 24,
                          ),
                          onPressed: cart.isProcessing
                              ? null
                              : () async {
                                  final hadPending = await recoverPendingPosSale(
                                    context,
                                    ref,
                                  );
                                  if (!hadPending && context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Không có thanh toán đang chờ đối soát',
                                        ),
                                      ),
                                    );
                                  }
                                },
                        ),
                      );
                    },
                  ),
                  Consumer(
                    builder: (context, ref, _) {
                      final qrRequests = ref.watch(activeQrRequestsProvider);
                      final stale = ref.watch(qrPipelineErrorProvider) != null;
                      if (qrRequests.isEmpty && !stale) {
                        return const SizedBox.shrink();
                      }
                      final hasPending = qrRequests.any((r) => r.isSubmitted);
                      final badgeColor = stale
                          ? Colors.grey.shade700
                          : hasPending
                          ? Colors.orange
                          : Colors.blue;

                      return Padding(
                        padding: EdgeInsets.only(right: isCompact ? 6 : 8),
                        child: GestureDetector(
                          onTap: () async {
                            final selectedReq =
                                await showModalBottomSheet<QrRequestModel>(
                                  context: context,
                                  isScrollControlled: true,
                                  backgroundColor: Colors.transparent,
                                  builder: (_) => const QrCounterQueueSheet(),
                                );
                            if (selectedReq != null && context.mounted) {
                              showModalBottomSheet(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (_) =>
                                    QrOrderReviewSheet(request: selectedReq),
                              );
                            }
                          },
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: isCompact ? 8 : 10,
                              vertical: isCompact ? 4 : 6,
                            ),
                            decoration: BoxDecoration(
                              color: badgeColor,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  stale
                                      ? Icons.wifi_off_rounded
                                      : Icons.bolt_rounded,
                                  size: isCompact ? 14 : 16,
                                  color: Colors.white,
                                ),
                                SizedBox(width: isCompact ? 2 : 4),
                                Text(
                                  isCompact
                                      ? 'QR (${qrRequests.length})'
                                      : 'Đơn QR (${qrRequests.length})',
                                  style: GoogleFonts.plusJakartaSans(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                    fontSize: isCompact ? 11 : 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),


                  // ── Thêm món vào thực đơn: chỉ Chủ quán / Quản lý (không cần module Kho) ──
                  if (canEditMenu) ...[
                    Tooltip(
                      message: 'Thêm món vào thực đơn',
                      child: GestureDetector(
                        onTap: () => _openQuickAddProduct(),
                        child: Container(
                          padding: EdgeInsets.all(isCompact ? 6 : 8),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius:
                                BorderRadius.circular(isCompact ? 10 : 12),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.20),
                              width: 1,
                            ),
                          ),
                          child: Icon(
                            Icons.add_rounded,
                            color: Colors.white,
                            size: isCompact ? 18 : 20,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: isCompact ? 6 : 8),
                  ],

                  // Cart badge
                  Tooltip(
                    message: 'Giỏ hàng',
                    child: GestureDetector(
                        key: _cartKey,
                        onTap: cart.isEmpty ? null : _openCart,
                        child: AnimatedContainer(
                          duration: 200.ms,
                          // Rộng cố định đủ cho "🛒 99" — hiện số món không đẩy các nút bên trái xê dịch
                          constraints: BoxConstraints(
                            minWidth: isCompact ? 60 : 92,
                          ),
                          alignment: Alignment.center,
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 8 : 12,
                            vertical: isCompact ? 6 : 8,
                          ),
                          decoration: BoxDecoration(
                            color: cart.isEmpty
                                ? Colors.white.withValues(alpha: 0.10)
                                : _kOrange,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.shopping_cart_rounded,
                                color: Colors.white,
                                size: isCompact ? 16 : 18,
                              ),
                              if (cart.itemCount > 0) ...[
                                SizedBox(width: isCompact ? 4 : 6),
                                Text(
                                  isCompact
                                      ? '${cart.itemCount}'
                                      : '${cart.itemCount} món',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: isCompact ? 12 : 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                      .animate(target: _cartPopTrigger.toDouble())
                      .scaleXY(
                        begin: 1.0,
                        end: 1.08,
                        duration: 150.ms,
                        curve: Curves.easeOut,
                      )
                      .then()
                      .scaleXY(begin: 1.08, end: 1.0, duration: 100.ms),
                  ),

                  SizedBox(width: isCompact ? 6 : 8),
                  // Xoá giỏ: luôn giữ chỗ (ẩn khi giỏ trống) để các nút không nhảy chỗ khi thêm món
                  Visibility(
                    visible: !cart.isEmpty,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: Tooltip(
                      message: 'Xoá giỏ hàng',
                      child: GestureDetector(
                        onTap: _confirmClearCart,
                        child: Container(
                          padding: EdgeInsets.all(isCompact ? 6 : 8),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.10),
                            borderRadius:
                                BorderRadius.circular(isCompact ? 10 : 12),
                          ),
                          child: Icon(
                            Icons.delete_sweep_rounded,
                            color: const Color(0x99FFFFFF),
                            size: isCompact ? 18 : 20,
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
      },
    );
  },
);
  }

  // ─────────────────────────────────────────────────────────────────────────
  // SEARCH BAR
  Widget _buildSearchBar() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [_kNavy, Color(0xFF252380)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Search field (white elevated) ──────────────────────────────
          Container(
            height: 46,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: TextField(
              controller: _searchCtrl,
              focusNode: _searchFocus,
              onChanged: (v) => setState(() => _searchQuery = v),
              style: const TextStyle(color: _kInk, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Tìm món, mã SKU...',
                hintStyle: TextStyle(color: _kMuted, fontSize: 14),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: _kMuted,
                  size: 20,
                ),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: Icon(
                          Icons.close_rounded,
                          color: _kMuted,
                          size: 18,
                        ),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // ── Action row: Đơn gần đây + Bếp ────────────────────────────
          Row(
            children: [
              // Nút Đơn gần đây
              GestureDetector(
                onTap: _openRecentOrders,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.history_rounded,
                        color: Colors.white70,
                        size: 16,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Đơn gần đây',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              // Kitchen send status hint (if module active)
              _PosKitchenSendHint(),
            ],
          ),
        ],
      ),
    );
  }

  void _openRecentOrders() {
    _searchFocus.unfocus(); // không thì đóng bảng xong ô tìm nhận lại con trỏ, bàn phím bật lên
    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _RecentOrdersSheet(),
    );
  }

  void _openCustomerPicker() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _CustomerPickerSheet(
        onSelect:
            (
              id,
              name,
              pts, {
              double walletReal = 0,
              double walletBonus = 0,
              int bonusCapPct = 15,
              DateTime? bonusExpiresAt,
            }) {
              ref
                  .read(cartProvider.notifier)
                  .setCustomer(
                    id,
                    name,
                    pts,
                    walletReal: walletReal,
                    walletBonus: walletBonus,
                    bonusCapPct: bonusCapPct,
                    bonusExpiresAt: bonusExpiresAt,
                  );
              Navigator.pop(ctx);
            },
      ),
    );
  }

  void _openTablePicker() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _TablePickerSheet(
        onSelect: (id, name) {
          ref.read(cartProvider.notifier).setTable(id, name);
          Navigator.pop(ctx);
        },
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // CATEGORY CHIPS
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildCategoryRow(List<String> categories) {
    return Container(
      height: 62,
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        itemCount: categories.length,
        itemBuilder: (_, i) {
          final cat = categories[i];
          final selected = cat == _selectedCategory;
          return GestureDetector(
            onTap: () => setState(() {
              _selectedCategory = cat;
              _searchCollapsed = false; // danh mục ít món không cuộn được → không tự mở lại ô tìm
            }),
            child: AnimatedContainer(
              duration: 180.ms,
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                gradient: selected
                    ? const LinearGradient(
                        colors: [Color(0xFF1A1860), _kNavyLight],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      )
                    : null,
                color: selected ? null : const Color(0xFFF0EEF8),
                borderRadius: BorderRadius.circular(20),
                border: selected
                    ? null
                    : Border.all(
                        color: _kNavy.withValues(alpha: 0.12),
                        width: 1,
                      ),
              ),
              child: Center(
                child: Text(
                  cat,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? Colors.white : _kInk,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // PRODUCT GRID
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildProductGrid(List<ProductModel> products) {
    final reduceMotion = _reducePosMotion(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Dùng width thực của khu vực (không phải width màn hình tổng)
        final w = constraints.maxWidth;
        final cols = w >= 900
            ? 4
            : w >= 600
            ? 3
            : 2;
        // Chưa món nào có ảnh: thẻ thấp lại cho thấy nhiều món hơn (thẻ cao 0.88 chừa chỗ ảnh
        // nhưng chỉ có biểu tượng mờ — Sunmi chỉ thấy ~4 món một màn).
        final anyImage = products.any(
          (p) => p.imageUrl != null && p.imageUrl!.isNotEmpty,
        );
        final aspectRatio = cols >= 4
            ? 1.1
            : cols >= 3
            ? 1.3
            : anyImage
            ? 0.88
            : 1.3;
        final delegate = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: aspectRatio,
        );

        // Khi dang filter 1 category cu the → grid don gian
        if (_selectedCategory != 'Tat ca' && _selectedCategory != 'Tất cả') {
          return GridView.builder(
            // 56 cuối: voi Boom giữa thanh dưới nhô lên ~40dp, không che hàng món cuối
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 56),
            gridDelegate: delegate,
            itemCount: products.length,
            itemBuilder: (_, i) {
              final card = _ProductCard(
                product: products[i],
                onTapWithDetails: (details) => _addToCart(products[i], details),
              );
              return reduceMotion
                  ? card
                  : card.animate(delay: staggerDelay(i, 40)).fadeIn(duration: 250.ms);
            },
          );
        }

        // Khi "Tat ca": group theo category voi section headers
        final Map<String, List<ProductModel>> grouped = {};
        final List<String> order = [];
        for (final p in products) {
          final cat = p.category?.isNotEmpty == true ? p.category! : 'Khac';
          if (!grouped.containsKey(cat)) {
            grouped[cat] = [];
            order.add(cat);
          }
          grouped[cat]!.add(p);
        }

        int globalIdx = 0;
        return CustomScrollView(
          slivers: [
            for (final cat in order) ...[
              // Section header
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 20, 12, 10),
                  child: Row(
                    children: [
                      Container(
                        width: 5,
                        height: 22,
                        decoration: BoxDecoration(
                          color: _kOrange,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        cat,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: _kInk,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text('${grouped[cat]!.length} món',
                        style: TextStyle(
                          fontSize: 12,
                          color: _kMuted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Grid for this category
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate((_, i) {
                    final idx = globalIdx;
                    globalIdx++;
                    final card = _ProductCard(
                      product: grouped[cat]![i],
                      onTapWithDetails: (details) =>
                          _addToCart(grouped[cat]![i], details),
                    );
                    return reduceMotion
                        ? card
                        : card
                              .animate(delay: (idx * 30).ms)
                              .fadeIn(duration: 220.ms);
                  }, childCount: grouped[cat]!.length),
                  gridDelegate: delegate,
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 4)),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 56)), // chừa chỗ voi Boom
          ],
        );
      },
    ); // end LayoutBuilder
  }

  Widget _buildEmptyProducts() {
    // Mất mạng mà chưa tải được thực đơn: KHÔNG mời "thêm sản phẩm đầu tiên" (nhân viên tưởng
    // quán mất thực đơn rồi tạo món trùng). Có mạng lại luồng thực đơn tự tải sau tối đa 10 giây.
    return ValueListenableBuilder<bool>(
      valueListenable: NetStatus.offline,
      child: _buildEmptyProductsOnline(), // dựng ở đây vì bên trong dùng ref.watch
      builder: (context, offline, online) =>
          offline && _searchQuery.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.wifi_off_rounded, size: 40, color: _kMuted),
                        SizedBox(height: 16),
                        Text(
                          'Chưa tải được thực đơn',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            color: _kMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Đang mất mạng. Có mạng lại thực đơn sẽ tự hiện.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: _kMuted),
                        ),
                      ],
                    ),
                  ),
                )
              : online!,
    );
  }

  Widget _buildEmptyProductsOnline() {
    final hasSearch = _searchQuery.isNotEmpty;
    final s = ref.watch(sessionProvider);
    final role = StaffService.canonicalRole(s?.role ?? '');
    // Thêm món vào thực đơn: chỉ Chủ quán / Quản lý (như nút "+" trên đầu màn).
    final canEditMenu =
        s != null && (s.isOwner || role == 'owner' || role == 'manager');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: _kNavy.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(
                hasSearch
                    ? Icons.search_off_rounded
                    : Icons.inventory_2_rounded,
                size: 40,
                color: _kMuted,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              hasSearch
                  ? 'Không tìm thấy "$_searchQuery"'
                  : 'Chưa có sản phẩm nào',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                color: _kMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              !canEditMenu
                  ? 'Nhờ Chủ quán hoặc Quản lý thêm món vào thực đơn.'
                  : hasSearch
                  ? 'Thêm sản phẩm mới với tên này?'
                  : 'Bấm nút bên dưới để thêm sản phẩm đầu tiên',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: _kMuted),
            ),
            if (canEditMenu) ...[
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () => _openQuickAddProduct(_searchQuery),
              style: ElevatedButton.styleFrom(
                backgroundColor: _kNavy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
              icon: const Icon(Icons.add_rounded, size: 20),
              label: Text(
                hasSearch ? 'Thêm "$_searchQuery"' : 'Thêm sản phẩm mới',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
            ],
          ],
        ),
      ),
    );
  }

  void _openQuickAddProduct([String prefillName = '']) {
    _searchFocus.unfocus(); // không thì đóng bảng xong ô tìm nhận lại con trỏ, bàn phím bật lên
    final products = ref.read(posProductsProvider).value ?? [];
    final storeCustomCats = products
        .map((p) => (p.category ?? '').trim())
        .where((c) => c.isNotEmpty && !const ['Đồ ăn', 'Đồ uống', 'Tráng miệng', 'Combo', 'Khác'].contains(c))
        .toSet()
        .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _QuickAddProductSheet(
        prefillName: prefillName,
        initialCustomCategories: storeCustomCats,
        onSaved: (name, price, costPrice, category, unit) async {
          try {
            await ref
                .read(productRepositoryProvider)
                .create(
                  name: name,
                  sellPrice: price,
                  costPrice: costPrice,
                  category: category.isEmpty ? null : category,
                  unit: unit.isEmpty ? 'phần' : unit,
                  isAvailable: true,
                );
            if (ctx.mounted) {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(
                  content: Text('✅ Đã thêm "$name" vào thực đơn'),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            }
          } catch (e, st) {
            AppLogger.error('pos_screen', 'Thêm món vào thực đơn thất bại: $e', e, st);
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(
                  content: Text('Thêm món thất bại. Hãy chụp lại báo chủ app.'),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            }
          }
        },
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // CART BAR — Thanh giỏ hàng nổi ở cuối màn hình
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildCartBar(CartState cart) {
    return GestureDetector(
      onTap: _openCart,
      child:
          Container(
                // Đáy 58: nằm trên nút voi Boom nhô lên giữa thanh điều hướng (trước 18 bị che).
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 58),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [_kNavy, _kNavyLight],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: [
                    BoxShadow(
                      color: _kNavy.withValues(alpha: 0.5),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    // Count badge
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _kOrange,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${cart.itemCount} món',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // Màn hẹp chỉ còn ~50dp cho dòng này ("2 loạ…"): ô cam đã ghi số món nên bỏ.
                    if (MediaQuery.sizeOf(context).width < 400)
                      const Spacer()
                    else
                    Expanded(
                      child: Text(
                        cart.lines.length == 1
                            ? cart.lines.first.productName
                            : '${cart.lines.length} loại món',
                        style: const TextStyle(
                          color: Color(0xD9FFFFFF),
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // Gui bep (dim khi module tat)
                    _PosKitchenSendBtn(
                      onPressed: () => _openKitchenConfirm(cart),
                    ),
                    const SizedBox(width: 6),
                    // Total + checkout
                    GestureDetector(
                      onTap: _openCheckout,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: _kOrange,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          fmtVnd(cart.total.toInt()),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              )
              .animate()
              .slideY(
                begin: 1,
                end: 0,
                duration: 300.ms,
                curve: Curves.easeOutCubic,
              )
              .fadeIn(duration: 250.ms),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // CART PANEL — Bottom sheet chi tiết giỏ hàng
  // ─────────────────────────────────────────────────────────────────────────
  void _openCart() {
    _searchFocus.unfocus(); // không thì đóng bảng xong ô tìm nhận lại con trỏ, bàn phím bật lên
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CartPanel(),
    );
  }

  void _openCheckout() => openPosCheckout(context, ref);

  void _openKitchenConfirm(CartState cart) {
    if (ref.read(posKitchenSendingProvider)) return; // lần gửi trước chưa xong
    // Chỉ gửi các line CHƯА sent
    final unsentLines = cart.lines
        .where((l) => !cart.isLineSent(l.lineId))
        .toList();
    if (unsentLines.isEmpty) return;

    // Tạo CartState tạm chỉ chứa unsent lines — dùng cho confirm sheet
    final unsentCart = CartState(lines: unsentLines);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      // Vuốt xuống là đóng ngay, không qua chặn "đang gửi": giỏ phải đứng yên tới khi gửi xong.
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => _KitchenConfirmSheet(
        cart: unsentCart,
        onConfirm: (note, itemNotes) => _sendCartToKitchen(
          unsentLines,
          kitchenNote: note,
          itemNotes: itemNotes,
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // GỬI BẾP TỪ POS (Hướng 1) — chỉ gửi unsent lines, giữ cart
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _sendCartToKitchen(
    List<CartLine> unsentLines, {
    String? kitchenNote,
    Map<String, String>? itemNotes,
  }) async {
    if (unsentLines.isEmpty || ref.read(posKitchenSendingProvider)) return;
    final sending = ref.read(posKitchenSendingProvider.notifier)..set(true);
    try {
      await _sendCartToKitchenUnguarded(unsentLines,
          kitchenNote: kitchenNote, itemNotes: itemNotes);
    } finally {
      sending.set(false);
    }
  }

  Future<void> _sendCartToKitchenUnguarded(List<CartLine> unsentLines,
      {String? kitchenNote, Map<String, String>? itemNotes}) async {
    final sb = Supabase.instance.client;
    const uuid = Uuid();
    final now = DateTime.now().toUtc().toIso8601String();
    final cartNotifier = ref.read(cartProvider.notifier);
    final cart = ref.read(cartProvider);
    final session = ref.read(sessionProvider);

    // Lấy store_id từ session
    final storeId = session?.storeId;
    if (storeId == null) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Chưa chọn quán'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    // Giỏ mang đi chưa có số: lấy "Mang đi N" trong ngày (đếm trên máy này) để bếp phân biệt khách.
    var tableLabel = cart.kitchenLabel;
    if (cart.tableName == null && cart.takeawayNo == null) {
      final prefs = await SharedPreferences.getInstance();
      final key = 'pos_mang_di_so_$storeId';
      final next = nextDailyTakeawayNo(
        prefs.getString(key),
        DateTime.now().toIso8601String().substring(0, 10),
      );
      await prefs.setString(key, next.saved);
      cartNotifier.setTakeawayNo(next.no);
      tableLabel = 'Mang đi ${next.no}';
    }

    // Mỗi giỏ MỘT phiên bếp: đợt 2 trở đi gửi tiếp vào phiên đó (máy chủ tự tăng "Đợt"). Nhiều phiên
    // thì thu ngân không huỷ được phiếu — một lượt PIN quản lý chỉ dùng được cho một phiên.
    String? sessionId =
        cart.kitchenSessionIds.isEmpty ? null : cart.kitchenSessionIds.first;
    String? createdSessionId;
    final itemIds = [for (final _ in unsentLines) uuid.v4()];
    var sent = false;
    int? round;
    try {
      if (sessionId == null) {
        sessionId = await _openTakeawaySession(sb, storeId, now);
        createdSessionId = sessionId;
      }

      // Ghi chú từng món + ghi chú chung "📋 …" → cột note của món, máy chủ chép sang phiếu bếp.
      String? noteOf(CartLine l) {
        final parts = [
          if ((itemNotes?[l.lineId] ?? '').isNotEmpty) itemNotes![l.lineId]!,
          if (kitchenNote != null && kitchenNote.isNotEmpty) '📋 $kitchenNote',
        ];
        return parts.isEmpty ? null : parts.join(' | ');
      }

      // Món vào phiên ở trạng thái CHƯA GỬI, rồi hàm máy chủ send_kitchen_ticket_v2 (như màn Bàn) tạo
      // phiếu + món phiếu + đánh dấu đã gửi trong MỘT giao dịch: rớt mạng không để phiếu dở ở bếp.
      await sb.from('ban_session_items').insert([
        for (var i = 0; i < unsentLines.length; i++)
          {
            'id': itemIds[i],
            'store_id': storeId,
            'session_id': sessionId,
            'product_id': unsentLines[i].productId,
            'product_name': unsentLines[i].productName,
            'unit_price': unsentLines[i].unitPrice, // cột gốc NOT NULL
            // Không gửi cột cũ 'price' (kiểu số nguyên): "35000.0" bị từ chối → gửi bếp lỗi (như màn Bàn).
            'quantity': unsentLines[i].quantity,
            'subtotal': unsentLines[i].subtotal,
            'note': noteOf(unsentLines[i]),
            'kitchen_status': 'chua_gui',
            'added_at': now,
          },
      ]);
      final res = await sb.rpc('send_kitchen_ticket_v2', params: {
        'p_session_id': sessionId,
        'p_store_id': storeId,
        'p_table_label': tableLabel,
        'p_zone_label': 'Mang đi',
        'p_note': session?.displayName,
        'p_item_ids': itemIds,
      });
      if (res is! Map || res['success'] != true) {
        throw Exception('send_kitchen_ticket_v2: $res');
      }
      round = (res['round'] as num?)?.toInt();
      sent = true;
    } catch (e, st) {
      AppLogger.error('pos_screen', 'Gửi bếp thất bại: $e', e, st);
      sent = await _settleFailedKitchenSend(sb, itemIds, createdSessionId, now);
    }

    if (sent) {
      cartNotifier.markLinesSent([for (final l in unsentLines) l.lineId]);
      if (createdSessionId != null) cartNotifier.addKitchenSession(createdSessionId);
    }
    if (!mounted) return;
    final sentCount = unsentLines.fold(0, (s, l) => s + l.quantity.toInt());
    ScaffoldMessenger.of(context).showSnackBar(
      sent
          ? SnackBar(
              content: Row(
                children: [
                  const Icon(
                    Icons.local_fire_department_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Đã gửi bếp${round == null ? '' : ' đợt $round'}: $tableLabel — $sentCount món',
                    ),
                  ),
                ],
              ),
              backgroundColor: _kOrange,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 2),
              margin: const EdgeInsets.all(12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            )
          : const SnackBar(
              content: Text(
                'Gửi bếp thất bại, bếp chưa nhận phiếu. Kiểm tra mạng rồi bấm "Bếp" gửi lại.',
              ),
              backgroundColor: Colors.red,
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: 8),
            ),
    );
  }

  /// Phiên bếp cho giỏ bán mang đi, trên khu "Bán mang đi" ẩn RIÊNG từng quán (mã sinh cố định từ mã
  /// quán; trước đây một mã chung cho mọi quán → quán khác bị RLS chặn 42501) và một bàn "Mang đi" ẩn
  /// ĐANG RẢNH. Máy chủ chỉ cho mỗi bàn một phiên mở (uq_ban_sessions_one_open_per_table), nên số bàn ẩn
  /// chỉ bằng số giỏ cùng lúc chưa thu tiền; thu tiền / huỷ xong bàn rảnh lại.
  Future<String> _openTakeawaySession(
    SupabaseClient sb,
    String storeId,
    String now,
  ) async {
    const uuid = Uuid();
    final zoneId = uuid.v5(Uuid.NAMESPACE_URL, 'quannho:pos-takeaway-zone:$storeId');
    if (!_takeawayReadyStores.contains(storeId)) {
      final exists = await sb
          .from('ban_zones')
          .select('id')
          .eq('id', zoneId)
          .maybeSingle();
      if (exists == null) {
        await sb.from('ban_zones').upsert({
          'id': zoneId,
          'store_id': storeId,
          'name': 'Bán mang đi',
          'color_value': 0xFFE85D20,
          'sort_order': 99,
          'is_active': false,
        }, onConflict: 'id');
      }
      _takeawayReadyStores.add(storeId);
    }

    final cachedIds = _takeawayTablesCache[storeId];
    final usedCache = cachedIds != null && cachedIds.isNotEmpty;
    var ids = usedCache
        ? List<String>.from(cachedIds)
        : [
            for (final t in await sb
                .from('ban_dining_tables')
                .select('id')
                .eq('store_id', storeId)
                .eq('zone_id', zoneId))
              t['id'] as String,
          ];
    if (ids.isNotEmpty) _takeawayTablesCache[storeId] = List<String>.from(ids);
    var busy = <String>{
      if (ids.isNotEmpty)
        for (final r in await sb
            .from('ban_sessions')
            .select('table_id')
            .inFilter('table_id', ids)
            .eq('status', 'open'))
          r['table_id'] as String,
    };
    String? tableId = ids.where((id) => !busy.contains(id)).firstOrNull;
    // Nhiều máy POS cùng bán mang đi: nếu mọi bàn trong cache đều bận, làm mới danh sách bàn 1 lần
    // từ DB để tái dùng bàn rảnh do máy khác tạo (tránh phình bàn ẩn), trước khi tạo thêm bàn mới.
    if (tableId == null && usedCache) {
      final freshIds = [
        for (final t in await sb
            .from('ban_dining_tables')
            .select('id')
            .eq('store_id', storeId)
            .eq('zone_id', zoneId))
          t['id'] as String,
      ];
      _takeawayTablesCache[storeId] = List<String>.from(freshIds);
      final extraIds = freshIds.where((id) => !ids.contains(id)).toList();
      if (extraIds.isNotEmpty) {
        final extraBusy = <String>{
          for (final r in await sb
              .from('ban_sessions')
              .select('table_id')
              .inFilter('table_id', extraIds)
              .eq('status', 'open'))
            r['table_id'] as String,
        };
        tableId = extraIds.where((id) => !extraBusy.contains(id)).firstOrNull;
      }
    }
    for (var attempt = 0; ; attempt++) {
      if (tableId == null) {
        tableId = uuid.v4();
        await sb.from('ban_dining_tables').insert({
          'id': tableId,
          'store_id': storeId,
          'zone_id': zoneId,
          'name': 'Mang đi',
          'label': 'Mang đi',
          'seats': 1,
          'shape': 'rect',
          'is_active': false,
        });
        _takeawayTablesCache[storeId] = [...?_takeawayTablesCache[storeId], tableId];
      }
      final sessionId = uuid.v4();
      try {
        await sb.from('ban_sessions').insert({
          'id': sessionId,
          'store_id': storeId,
          'table_id': tableId,
          'status': 'open',
          'guest_count': 1,
          'opened_at': now,
        });
        return sessionId;
      } on PostgrestException catch (e) {
        // Bàn trong cache bị xoá ngoài ý muốn (FK 23503) → xoá cache để tự tạo bàn mới.
        if (e.code == '23503') {
          _takeawayTablesCache.remove(storeId);
          _takeawayReadyStores.remove(storeId);
          if (attempt == 0) {
            tableId = null;
            continue;
          }
        }
        // Máy khác vừa mở phiên trên đúng bàn rảnh này → lấy bàn mới.
        if (e.code != '23505' || attempt > 0) rethrow;
        tableId = null;
      }
    }
  }

  /// Gửi bếp báo lỗi: hỏi lại máy chủ. Món đã thành "đã gửi" (mất phản hồi sau khi máy chủ gửi xong)
  /// → coi như thành công, vì gửi lại sẽ thành phiếu trùng. Chưa gửi → xoá món dở (chưa gửi thì xoá
  /// không cần duyệt) và đóng phiên vừa mở, để không còn phiên treo trên bàn Mang đi.
  Future<bool> _settleFailedKitchenSend(
    SupabaseClient sb,
    List<String> itemIds,
    String? createdSessionId,
    String now,
  ) async {
    try {
      final rows = await sb
          .from('ban_session_items')
          .select('kitchen_status')
          .inFilter('id', itemIds);
      if (rows.isNotEmpty && rows.every((r) => r['kitchen_status'] == 'da_gui')) {
        return true;
      }
      if (rows.isNotEmpty) {
        await sb
            .from('ban_session_items')
            .delete()
            .inFilter('id', itemIds)
            .eq('kitchen_status', 'chua_gui');
      }
      if (createdSessionId != null) {
        await sb
            .from('ban_sessions')
            .update({'status': 'cancelled', 'closed_at': now})
            .eq('id', createdSessionId)
            .eq('status', 'open');
      }
    } catch (e) {
      debugPrint('[POS→Bếp] dọn lần gửi lỗi: $e');
    }
    return false;
  }

  void _addToCart(ProductModel product, TapUpDetails details) {
    // Món "tạm ngưng bán" (Kho hàng → tắt bán) — khoá như quy chuẩn qn.md.
    if (!product.isAvailable) {
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${product.name} đang tạm ngưng bán'),
          backgroundColor: _kRed,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2)));
      return;
    }
    // Block sản phẩm hết hàng — không cho thêm vào giỏ (món bán theo công thức: không xét tồn của chính món)
    if (product.stockQty <= 0 &&
        locksOnOwnStock(product, ref.read(recipeProductIdsProvider).value ?? const {})) {
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.block_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Text('${product.name} đã hết hàng'),
            ],
          ),
          backgroundColor: _kRed,
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 100),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
      return;
    }
    HapticFeedback.selectionClick();

    // Kích hoạt hiệu ứng bay mượt mà
    CartAnimationHelper.runFlyAnimation(
      context: context,
      startOffset: details.globalPosition,
      endOffset: _getCartOffset(),
      color: _kOrange,
      onComplete: () {
        if (!mounted) return;
        setState(() {
          _cartPopTrigger++;
        });
        HapticFeedback.lightImpact();
      },
    );

    ref.read(cartProvider.notifier).addProduct(product);
  }

  void _confirmClearCart() {
    // Có món đã gửi bếp → phải huỷ phiếu bếp (báo bếp) rồi mới xoá giỏ.
    if (ref.read(cartProvider).kitchenSessionIds.isNotEmpty) {
      cancelPosKitchenTickets(context, ref).then((ok) {
        if (ok && mounted) ref.read(cartProvider.notifier).clearCart();
      });
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Xóa giỏ hàng?',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: const Text('Tất cả món trong giỏ sẽ bị xóa.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Huỷ'),
          ),
          TextButton(
            onPressed: () {
              ref.read(cartProvider.notifier).clearCart();
              Navigator.pop(ctx);
            },
            child: const Text('Xóa', style: TextStyle(color: _kRed)),
          ),
        ],
      ),
    );
  }

  String _fmt(int v) => fmtMoney(v.toDouble());
}

// ─────────────────────────────────────────────────────────────────────────────
// PRODUCT CARD WIDGET
// ─────────────────────────────────────────────────────────────────────────────
class _ProductCard extends ConsumerWidget {
  final ProductModel product;
  final Function(TapUpDetails) onTapWithDetails;

  const _ProductCard({required this.product, required this.onTapWithDetails});

  // Category-based icon + accent color
  static const Map<String, ({IconData icon, Color color})> _catStyle = {
    'Đồ uống': (icon: Icons.local_cafe_rounded, color: Color(0xFF1565C0)),
    'Đồ ăn': (icon: Icons.restaurant_rounded, color: Color(0xFFE65100)),
    'Tráng miệng': (icon: Icons.cake_rounded, color: Color(0xFF880E4F)),
  };

  Widget _iconFallback(Color accent, IconData icon, double box, double sz) =>
      Container(
        color: accent.withValues(alpha: 0.12),
        child: Center(
          child: Icon(icon, color: accent, size: sz),
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inCartQty = ref.watch(
      cartProvider.select(
        (cart) => cart.lines
            .where((line) => line.productId == product.id)
            .fold<int>(0, (sum, line) => sum + line.quantity.toInt()),
      ),
    );
    // Món bán theo công thức: tồn của chính món không đổi khi bán → không khoá / báo sắp hết theo nó.
    final tracked = locksOnOwnStock(
      product,
      ref.watch(recipeProductIdsProvider).value ?? const {},
    );
    final isOutOfStock = tracked && product.stockQty <= 0;
    // Tạm ngưng bán (tắt bán ở Kho hàng) → khoá giống hết tồn.
    final isPaused = !product.isAvailable;
    final isLocked = isOutOfStock || isPaused;
    final isLowStock =
        !isOutOfStock &&
        tracked &&
        product.stockQty <= product.minStock;
    // Cảnh báo 86'd mềm theo tồn nguyên liệu công thức (không bao giờ khoá bán hàng).
    final recipeLowServings = !isLocked && !isLowStock
        ? ref.watch(recipeLowStockMapProvider)[product.id]
        : null;

    // Determine visual style based on category
    final cat = product.category ?? '';
    final style = _catStyle[cat];
    final accent = style?.color ?? _kNavy;
    final catIcon = style?.icon ?? Icons.fastfood_rounded;

    final isInCart = inCartQty > 0;
    final nameParts = splitNameVariant(product.name);

    return Opacity(
      // Mờ 50% khi hết hàng — vẫn hiện để biết món tồn tại nhưng disable
      opacity: isLocked ? 0.45 : 1.0,
      child: GestureDetector(
        // onTapUp, không phải onTapDown: lướt tay cuộn qua thẻ món từng tự cộng món (Bò Đen 29/10).
        onTapUp:
            isLocked
            ? null
            : onTapWithDetails, // disable click khi hết hàng
        onLongPress: () {
          HapticFeedback.mediumImpact();
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => _PosAddItemsSheet(),
          );
        },
        child: LayoutBuilder(
          builder: (ctx2, cs) {
            final w = cs.maxWidth;
            final h = cs.maxHeight;
            final isCompact = w < 260;
            final isTiny = w < 160;
            final pad = isTiny
                ? 8.0
                : isCompact
                ? 10.0
                : 14.0;
            final iconBox = isTiny
                ? 32.0
                : isCompact
                ? 40.0
                : 52.0;
            final iconSz = isTiny
                ? 16.0
                : isCompact
                ? 20.0
                : 26.0;
            final nameSize = isTiny
                ? 13.0
                : isCompact
                ? 16.0
                : 22.0;
            final priceSize = isTiny
                ? 11.0
                : isCompact
                ? 13.0
                : 17.0;
            final radius = isCompact ? 16.0 : 22.0;
            final imageCacheWidth = (w * MediaQuery.devicePixelRatioOf(ctx2))
                .round()
                .clamp(128, 1024)
                .toInt();
            // Format giá ngắn gọn cho card: 20K, 150K, 1.5Tr
            String fmtCard(int v) {
              if (v >= 1000000)
                return '${(v / 1000000).toStringAsFixed(v % 1000000 == 0 ? 0 : 1)}Tr';
              if (v >= 1000)
                return '${(v / 1000).toStringAsFixed(v % 1000 == 0 ? 0 : 1)}K';
              return '${v}Đ';
            }

            return AnimatedContainer(
              duration: 150.ms,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: isInCart ? accent : _kBorder,
                  width: isInCart ? 1.5 : 0.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: isInCart
                        ? accent.withValues(alpha: 0.14)
                        : Colors.black.withValues(alpha: 0.06),
                    blurRadius: isInCart ? 12 : 6,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  // ── Nền: full ảnh (nếu có) hoặc layout icon cũ ──
                  if (product.imageUrl != null &&
                      product.imageUrl!.isNotEmpty) ...[
                    // Full-card image
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: Image.network(
                          product.imageUrl!,
                          fit: BoxFit.cover,
                          cacheWidth: imageCacheWidth,
                          filterQuality: FilterQuality.low,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => const SizedBox(),
                        ),
                      ),
                    ),
                    // Gradient overlay — tối phía dưới để đọc chữ
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.55),
                              ],
                              stops: const [0.35, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Thanh nền mờ + Tên + giá ở dưới
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: ClipRRect(
                        borderRadius: BorderRadius.only(
                          bottomLeft: Radius.circular(radius),
                          bottomRight: Radius.circular(radius),
                        ),
                        child: Container(
                          padding: EdgeInsets.fromLTRB(pad, 8, pad, pad),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.42),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                nameParts.base,
                                style: TextStyle(
                                  fontSize: nameSize + 4,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                  height: 1.2,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              SizedBox(height: isCompact ? 1 : 2),
                              Row(
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Text(
                                          fmtVnd(product.sellPrice.toInt()),
                                          style: TextStyle(
                                            fontSize: priceSize + 3,
                                            fontWeight: FontWeight.w900,
                                            color: const Color(0xFFFFD54F),
                                            letterSpacing: -0.3,
                                          ),
                                        ),
                                        if (nameParts.variant != null) ...[
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: _VariantTag(
                                              nameParts.variant!,
                                              fontSize: priceSize - 2,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (isPaused)
                                        _StockBadge('Tạm ngưng', _kRed,
                                            const Color(0xFFFFEBEE))
                                      else if (isOutOfStock)
                                    _StockBadge(
                                      'Hết',
                                      _kRed,
                                      const Color(0xFFFFEBEE),
                                    )
                                  else if (isLowStock)
                                    _StockBadge(
                                      '${product.stockQty.toInt()}',
                                      const Color(0xFFE65100),
                                      const Color(0xFFFFF3E0),
                                    )
                                  else if (recipeLowServings != null)
                                    _StockBadge(
                                      recipeLowServings < 1
                                          ? 'Thiếu NL'
                                          : '~${recipeLowServings.floor()}',
                                      const Color(0xFFB45309),
                                      const Color(0xFFFEF3C7),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ] else ...[
                    // Layout gradient theo danh mục — không có ảnh
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [accent.withValues(alpha: 0.85), accent],
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Icon căn giữa phần trên card — trang trí có chủ đích (thẻ thấp: bỏ, nhường chữ)
                    if (h >= 160)
                    Positioned.fill(
                      child: Align(
                        alignment: const Alignment(0, -0.25),
                        child: Icon(
                          catIcon,
                          size: isTiny
                              ? 28
                              : isCompact
                              ? 36
                              : 44,
                          color: Colors.white.withValues(alpha: 0.28),
                        ),
                      ),
                    ),
                    // Tên + giá ở dưới
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: ClipRRect(
                        borderRadius: BorderRadius.only(
                          bottomLeft: Radius.circular(radius),
                          bottomRight: Radius.circular(radius),
                        ),
                        child: Container(
                          padding: EdgeInsets.fromLTRB(pad, 8, pad, pad),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.18),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                nameParts.base,
                                style: TextStyle(
                                  fontSize: nameSize + 2,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                  height: 1.2,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              SizedBox(height: isCompact ? 1 : 2),
                              Row(
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Text(
                                          fmtVnd(product.sellPrice.toInt()),
                                          style: TextStyle(
                                            fontSize: priceSize + 1,
                                            fontWeight: FontWeight.w900,
                                            color: Colors.white.withValues(
                                              alpha: 0.92,
                                            ),
                                            letterSpacing: -0.3,
                                          ),
                                        ),
                                        if (nameParts.variant != null) ...[
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: _VariantTag(
                                              nameParts.variant!,
                                              fontSize: priceSize - 2,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                      if (isPaused)
                                        _StockBadge('Tạm ngưng', _kRed,
                                            const Color(0xFFFFEBEE))
                                      else
                                  if (isOutOfStock)
                                    _StockBadge(
                                      'Hết',
                                      _kRed,
                                      const Color(0xFFFFEBEE),
                                    )
                                  else if (isLowStock)
                                    _StockBadge(
                                      '${product.stockQty.toInt()}',
                                      const Color(0xFFE65100),
                                      const Color(0xFFFFF3E0),
                                    )
                                  else if (recipeLowServings != null)
                                    _StockBadge(
                                      recipeLowServings < 1
                                          ? 'Thiếu NL'
                                          : '~${recipeLowServings.floor()}',
                                      const Color(0xFFB45309),
                                      const Color(0xFFFEF3C7),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],

                  // ── Top-right controls: [−] xN  OR  [+] ──
                  Positioned(
                    right: 6,
                    top: 6,
                    child: isInCart
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Nut tru
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  final ok = ref
                                      .read(cartProvider.notifier)
                                      .decreaseQtyByProductId(product.id);
                                  if (!ok) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Món này đã gửi bếp — muốn bớt hãy mở giỏ, bấm "Huỷ phiếu bếp".',
                                        ),
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  }
                                },
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: accent,
                                      width: 1.5,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.18),
                                        blurRadius: 4,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    Icons.remove_rounded,
                                    color: accent,
                                    size: 20,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              // Qty badge
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: accent,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  'x$inCartQty',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ).animate().scale(
                                begin: const Offset(0.6, 0.6),
                                duration: 200.ms,
                                curve: Curves.elasticOut,
                              ),
                            ],
                          )
                        : Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(color: _kBorder, width: 1),
                            ),
                            child: const Icon(
                              Icons.add_rounded,
                              color: _kMuted,
                              size: 14,
                            ),
                          ),
                  ),
                ],
              ),
            ); // AnimatedContainer
          },
        ), // LayoutBuilder
      ), // GestureDetector
    ); // Opacity
  }

  String _fmt(int v) => fmtMoney(v.toDouble());
}

class _StockBadge extends StatelessWidget {
  final String text;
  final Color textColor;
  final Color bgColor;
  const _StockBadge(this.text, this.textColor, this.bgColor);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: bgColor,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: textColor,
      ),
    ),
  );
}

/// Phần trong ngoặc cuối tên món ("phần nhỏ", "Đá/Nóng"), nằm cạnh giá trên thẻ món.
class _VariantTag extends StatelessWidget {
  final String text;
  final double fontSize;
  const _VariantTag(this.text, {required this.fontSize});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.22),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w800,
        color: Colors.white,
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// CART PANEL — Bottom sheet giỏ hàng đầy đủ
// ─────────────────────────────────────────────────────────────────────────────
// ─────────────────────────────────────────────────────────────────────────────
// HUỶ PHIẾU BẾP (Bán hàng) — trước đây xoá món đã gửi khỏi giỏ là bếp không hề biết.
// Máy chủ từ chối thu tiền phiên bếp có món đã huỷ (SESSION_CART_CHANGED) nên huỷ cả
// các phiếu đã gửi của giỏ, không huỷ lẻ; món vẫn ở lại giỏ dạng CHƯA gửi để bớt rồi gửi
// lại hoặc xoá. Ghi DB như "Huỷ món" ở Quản lý bàn: lý do + duyệt quản lý (PIN).
// ─────────────────────────────────────────────────────────────────────────────
Future<bool> cancelPosKitchenTickets(BuildContext context, WidgetRef ref) async {
  // Lấy sẵn trước mọi lần chờ: đóng giỏ giữa chừng thì `ref` của nó không dùng được nữa
  // (từng để máy chủ đã huỷ mà giỏ vẫn giữ phiếu cũ → thu tiền bị từ chối).
  final cartNotifier = ref.read(cartProvider.notifier);
  final banRepo = ref.read(banRepositoryProvider);
  final cart = ref.read(cartProvider);
  final session = ref.read(sessionProvider);
  final sessionIds = cart.kitchenSessionIds.toList();
  if (sessionIds.isEmpty) return true;
  final sentLines = cart.lines.where((l) => cart.isLineSent(l.lineId)).toList();

  final reason = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CancelKitchenDialog(lines: sentLines),
  );
  if (reason == null || !context.mounted) return false;

  // Chủ quán / Quản lý tự duyệt; người khác nhập PIN quản lý (lượt duyệt dùng cho 1 lần ghi món).
  final role = StaffService.canonicalRole(session?.role ?? '');
  Map<String, String>? approval;
  if (session != null &&
      (session.isOwner || role == 'owner' || role == 'manager')) {
    approval = {'id': session.userId, 'name': session.displayName};
  } else if (session?.storeId != null) {
    approval = await showDialog<Map<String, String>?>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ManagerPinInputDialog(storeId: session!.storeId!),
    );
  }
  AppLogger.action(
    'manager_approval',
    'Duyệt huỷ phiếu bếp (Bán hàng)',
    table: cart.kitchenLabel,
    approver: approval?['name'],
    result: approval == null ? 'không duyệt/hủy' : 'ok',
    critical: true,
    level: approval == null ? 'WARNING' : 'INFO',
  );
  if (approval == null || !context.mounted) return false;

  final sb = Supabase.instance.client;
  final now = DateTime.now().toUtc().toIso8601String();
  try {
    // Một lần ghi cho mọi món của các phiếu (lượt PIN chỉ dùng được một lần).
    await sb
        .from('ban_session_items')
        .update({'kitchen_status': 'huy'})
        .inFilter('session_id', sessionIds)
        .neq('kitchen_status', 'huy');
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Chưa huỷ được phiếu bếp: $e'),
          backgroundColor: _kRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return false;
  }
  try {
    // Phiếu → huỷ kèm giờ huỷ (màn bếp hiện thẻ "ĐÃ HUỶ"); món trên phiếu → xong.
    await sb
        .from('kitchen_tickets')
        .update({'status': 'huy', 'done_at': now})
        .inFilter('session_id', sessionIds)
        .inFilter('status', ['cho', 'dang_lam']);
    final tickets = await sb
        .from('kitchen_tickets')
        .select('id')
        .inFilter('session_id', sessionIds);
    final ticketIds = [for (final t in tickets) t['id'] as String];
    if (ticketIds.isNotEmpty) {
      await sb
          .from('kitchen_ticket_items')
          .update({'done': true})
          .inFilter('ticket_id', ticketIds);
    }
    await sb
        .from('ban_sessions')
        .update({'status': 'cancelled', 'closed_at': now})
        .inFilter('id', sessionIds)
        .eq('status', 'open');
  } catch (e) {
    // Món đã thành HUỶ nhưng phiếu/phiên chưa: báo lỗi, giữ giỏ như cũ để bấm lại (bước món đã lọc
    // `neq huy` nên làm lại an toàn). Trước đây lỗi bị nuốt mà vẫn báo "đã huỷ" → bếp vẫn nấu.
    AppLogger.error('pos_screen', 'Huỷ phiếu bếp (phiếu/phiên) lỗi: $e', e);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Chưa huỷ xong phiếu bếp, bấm "Huỷ phiếu bếp" lại: $e'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return false;
  }
  try {
    await banRepo.logVoidEvent(
      voidType: 'void_item',
      referenceId: sessionIds.first,
      label: '${cart.kitchenLabel} (Huỷ phiếu bếp)',
      requestedByUserId: session?.userId ?? '',
      requestedByName: session?.displayName ?? 'Nhân viên',
      approvedByUserId: approval['id'] ?? '',
      approvedByName: approval['name'] ?? 'Quản lý',
      reason: reason,
      amount: sentLines.fold<double>(0, (s, l) => s + l.subtotal),
      details: [
        for (final l in sentLines)
          {
            'product_name': l.productName,
            'quantity': l.quantity,
            'subtotal': l.subtotal,
          },
      ],
    );
  } catch (e) {
    debugPrint('[POS] void_audit_logs huỷ phiếu bếp: $e');
  }

  cartNotifier.unsendAll();
  AppLogger.action(
    'pos_cancel_kitchen',
    'Huỷ phiếu bếp',
    table: cart.kitchenLabel,
    sessionId: sessionIds.join(','),
    lines: sentLines.length,
    reason: reason,
    approver: approval['name'],
    critical: true,
  );
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Đã huỷ phiếu bếp — bếp nhận phiếu HUỶ. Món vẫn trong giỏ (chưa gửi).',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
  return true;
}

/// Hỏi lý do huỷ phiếu bếp (bắt buộc) — cùng bộ lý do với "Huỷ món" ở Quản lý bàn.
class _CancelKitchenDialog extends StatefulWidget {
  final List<CartLine> lines;
  const _CancelKitchenDialog({required this.lines});

  @override
  State<_CancelKitchenDialog> createState() => _CancelKitchenDialogState();
}

class _CancelKitchenDialogState extends State<_CancelKitchenDialog> {
  String? _reason;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text(
        'Huỷ phiếu đã gửi bếp?',
        style: TextStyle(fontWeight: FontWeight.w800),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final l in widget.lines)
              Text(
                '• ${l.productName} × ${fmtQty(l.quantity)}',
                style: const TextStyle(fontSize: 14),
              ),
            const SizedBox(height: 8),
            const Text(
              'Bếp sẽ nhận phiếu HUỶ. Món vẫn nằm trong giỏ (chưa gửi): bớt món rồi gửi bếp lại, hoặc xoá giỏ.',
              style: TextStyle(fontSize: 12.5, color: _kMuted),
            ),
            const SizedBox(height: 12),
            const Text(
              'Lý do huỷ *',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            for (final r in const [
              'Khách đổi ý',
              'Nhân viên nhập nhầm',
              'Hết món',
              'Khác',
            ])
              RadioListTile<String>(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(r, style: const TextStyle(fontSize: 13)),
                value: r,
                groupValue: _reason,
                onChanged: (v) => setState(() => _reason = v),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Không huỷ'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _kRed),
          onPressed: _reason == null
              ? null
              : () => Navigator.pop(context, _reason),
          child: const Text('Huỷ phiếu bếp'),
        ),
      ],
    );
  }
}

class _CartPanel extends ConsumerWidget {
  /// [isPanel] = true khi dùng làm side panel (desktop)
  /// [isPanel] = false khi dùng làm modal bottom sheet (mobile)
  final bool isPanel;

  /// Bố cục rộng (máy tính bảng / PC / web): nút "Gửi bếp" nằm trong giỏ, giống thanh giỏ trên điện thoại.
  final void Function(CartState cart)? onSendKitchen;
  const _CartPanel({this.isPanel = false, this.onSendKitchen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    // Bàn phím (ô SĐT khách, ghi chú đơn) → đẩy giỏ lên trên bàn phím; panel thì Scaffold tự co.
    final kb = isPanel ? 0.0 : MediaQuery.viewInsetsOf(context).bottom;

    return Container(
      margin: EdgeInsets.only(bottom: kb),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: isPanel
            ? null // panel: vuông hết
            : const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      constraints: isPanel
          ? null // panel: full height
          : BoxConstraints(
              maxHeight: kb > 0
                  ? (MediaQuery.sizeOf(context).height - kb) * 0.9
                  : MediaQuery.sizeOf(context).height * 0.75,
            ),
      child: Column(
        mainAxisSize: isPanel ? MainAxisSize.max : MainAxisSize.min,
        children: [
          // Handle + header
          Padding(
            padding: EdgeInsets.fromLTRB(20, isPanel ? 16 : 12, 16, 4),
            child: Column(
              children: [
                // Drag handle (chỉ hiện khi là sheet, không hiện trong panel)
                if (!isPanel) ...[
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: _kBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                Row(
                  children: [
                    Text(
                      // Đã gửi bếp: tiêu đề thành "Mang đi N" như trên phiếu bếp để gọi khách
                      // (ngắn như "Giỏ hàng", hàng tiêu đề không tràn trên 360dp).
                      cart.takeawayNo == null
                          ? 'Giỏ hàng'
                          : 'Mang đi ${cart.takeawayNo}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: _kInk,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _kOrange.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${cart.itemCount} món',
                        style: const TextStyle(
                          color: _kOrange,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const Spacer(),
                    // Permission guard: chỉ owner/manager mới được xoá giỏ hàng
                    PermissionGuard(
                      action: 'pos.cancel_bill',
                      behavior: PermissionBehavior.blockWithToast,
                      blockMessage: 'Bạn không có quyền huỷ đơn hàng',
                      child: TextButton(
                        onPressed: () async {
                          final cartNotifier = ref.read(cartProvider.notifier);
                          // Món đã gửi bếp: huỷ phiếu bếp (báo bếp) trước rồi mới xoá.
                          if (cart.kitchenSessionIds.isNotEmpty &&
                              !await cancelPosKitchenTickets(context, ref)) {
                            return;
                          }
                          cartNotifier.clearCart();
                          if (!isPanel && context.mounted) Navigator.pop(context);
                        },
                        child: const Text(
                          'Xóa hết',
                          style: TextStyle(color: _kRed, fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: _kBorder),

          // Cart lines
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: cart.lines.length,
              itemBuilder: (_, i) {
                final line = cart.lines[i];
                return _CartLineRow(line: line);
              },
            ),
          ),

          // ── Huỷ phiếu bếp: mờ khi chưa gửi bếp, sáng đỏ sau khi đã gửi ──
          if (ref.watch(posKitchenModuleActiveProvider) && cart.lines.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _kRed,
                    side: BorderSide(
                      color: cart.kitchenSessionIds.isEmpty
                          ? _kBorder
                          : _kRed,
                    ),
                  ),
                  onPressed: cart.kitchenSessionIds.isEmpty
                      ? null
                      : () => cancelPosKitchenTickets(context, ref),
                  icon: const Icon(Icons.cancel_outlined, size: 18),
                  label: Text(
                    cart.kitchenSessionIds.isEmpty
                        ? 'Huỷ phiếu bếp (chưa gửi bếp)'
                        : 'Huỷ phiếu bếp (${cart.lines.where((l) => cart.isLineSent(l.lineId)).fold<double>(0, (s, l) => s + l.quantity).toInt()} món đã gửi)',
                  ),
                ),
              ),
            ),

          // ── Ghi chú đơn hàng ──────────────────────────────────────────
          _OrderNoteRow(cart: cart),

          // ── Chọn khách hàng ──────────────────────────────────────────
          _CustomerPickerRow(cart: cart),

          // Total + checkout
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: _kInk.withValues(alpha: 0.06),
                  blurRadius: 8,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Tổng cộng',
                      style: TextStyle(
                        fontSize: 15,
                        color: _kMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      fmtVnd(cart.subtotal.toInt()),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: _kNavy,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                    if (onSendKitchen != null && cart.lines.isNotEmpty) ...[
                      _PanelKitchenSendBtn(
                          onPressed: () => onSendKitchen!(cart)),
                      const SizedBox(height: 10)
                    ],
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton.icon(
                    onPressed: cart.isProcessing
                        ? null
                        : () => openPosCheckout(context, ref),
                    icon: const Icon(Icons.payment_rounded),
                    label: const Text(
                      'Thanh toán',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kNavy,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      elevation: 0,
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
// ORDER NOTE ROW — Ghi chú cả đơn hàng
// ─────────────────────────────────────────────────────────────────────────────
class _OrderNoteRow extends ConsumerWidget {
  final CartState cart;
  const _OrderNoteRow({required this.cart});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final note = cart.orderNote;
    final notifier = ref.read(cartProvider.notifier);

    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => _OrderNoteSheet(
            initialNote: note ?? '',
            onSave: (v) => notifier.setOrderNote(v.isEmpty ? null : v),
            onClear: () => notifier.setOrderNote(null),
          ),
        );
      },
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: note != null ? _kOrange.withValues(alpha: 0.07) : _kBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: note != null ? _kOrange.withValues(alpha: 0.30) : _kBorder,
            width: note != null ? 1.2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              note != null ? Icons.notes_rounded : Icons.add_comment_outlined,
              size: 16,
              color: note != null ? _kOrange : _kMuted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: note != null
                  ? Text(
                      note,
                      style: const TextStyle(
                        fontSize: 13,
                        color: _kOrange,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  : const Text(
                      'Thêm ghi chú đơn hàng',
                      style: TextStyle(fontSize: 13, color: _kMuted),
                    ),
            ),
            if (note != null)
              GestureDetector(
                onTap: () => notifier.setOrderNote(null),
                child: const Icon(
                  Icons.close_rounded,
                  size: 14,
                  color: _kMuted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ORDER NOTE SHEET
// ─────────────────────────────────────────────────────────────────────────────
class _OrderNoteSheet extends StatefulWidget {
  final String initialNote;
  final ValueChanged<String> onSave;
  final VoidCallback onClear;
  const _OrderNoteSheet({
    required this.initialNote,
    required this.onSave,
    required this.onClear,
  });
  @override
  State<_OrderNoteSheet> createState() => _OrderNoteSheetState();
}

class _OrderNoteSheetState extends State<_OrderNoteSheet> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialNote);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: _kBorder,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _kNavy.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.receipt_long_rounded,
                      color: _kNavy,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Ghi chú đơn hàng',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: _kInk,
                            letterSpacing: -0.3,
                          ),
                        ),
                        Text(
                          'Áp dụng cho toàn bộ đơn',
                          style: TextStyle(fontSize: 12, color: _kMuted),
                        ),
                      ],
                    ),
                  ),
                  if (widget.initialNote.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        widget.onClear();
                        Navigator.pop(context);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: _kRed.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'Xóa',
                          style: TextStyle(
                            fontSize: 12,
                            color: _kRed,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _ctrl,
                autofocus: true,
                maxLines: 3,
                style: const TextStyle(fontSize: 14, color: _kInk),
                decoration: InputDecoration(
                  hintText: 'Vd: khách dị ứng hành, giao trước 12h...',
                  hintStyle: TextStyle(color: _kMuted.withValues(alpha: 0.7)),
                  filled: true,
                  fillColor: _kBg,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: _kBorder),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: _kNavy, width: 1.5),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: _kBorder),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: () {
                    widget.onSave(_ctrl.text.trim());
                    Navigator.pop(context);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    'Lưu ghi chú',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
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
class _CartLineRow extends ConsumerWidget {
  final CartLine line;
  const _CartLineRow({required this.line});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(cartProvider.notifier);
    final isSent = ref.watch(cartProvider).isLineSent(line.lineId);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          // Product info + note
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Tên món
                Row(
                  children: [
                    if (isSent)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(
                            0xFFE85D20,
                          ).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'đã gửi bếp',
                          style: TextStyle(
                            fontSize: 10,
                            color: Color(0xFFE85D20),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        line.productName,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: _kInk,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                // Giá đơn vị + nút ghi chú (tự động xuống dòng khi màn hình hẹp)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      fmtVnd(line.unitPrice.toInt()),
                      style: const TextStyle(fontSize: 12, color: _kMuted),
                    ),
                    // Nút ghi chú — luôn hiển thị, đủ target size
                    GestureDetector(
                      onTap: () => _openItemNoteSheet(context, notifier, line),
                      child: line.note != null && line.note!.isNotEmpty
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: _kOrange.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: _kOrange.withValues(alpha: 0.40),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.edit_note_rounded,
                                    size: 13,
                                    color: _kOrange,
                                  ),
                                  const SizedBox(width: 4),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 80,
                                    ),
                                    child: Text(
                                      line.note!,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: _kOrange,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: _kBg,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: _kBorder),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.add_rounded,
                                    size: 12,
                                    color: _kMuted,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Ghi chú',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: _kMuted,
                                      fontWeight: FontWeight.w600,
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
          ),
          // Qty controls — ẨN -/+ khi đã gửi bếp
          Container(
            decoration: BoxDecoration(
              color: _kBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                if (!isSent)
                  _QBtn(
                    icon: line.quantity <= 1
                        ? Icons.delete_outline_rounded
                        : Icons.remove_rounded,
                    color: line.quantity <= 1 ? _kRed : _kMuted,
                    onTap: () => notifier.decreaseQty(line.lineId),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(
                    '${line.quantity.toInt()}',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: _kInk,
                    ),
                  ),
                ),
                if (!isSent)
                  _QBtn(
                    icon: Icons.add_rounded,
                    color: _kNavy,
                    onTap: () {
                        // Món đã trong giỏ rồi mới bị tắt bán / hết tồn: không cho tăng thêm.
                        final product = ref
                            .read(posProductsProvider)
                            .value
                            ?.where((p) => p.id == line.productId)
                            .firstOrNull;
                        final recipeIds =
                            ref.read(recipeProductIdsProvider).value ?? const <String>{};
                        if (product != null && !posProductSellable(product, recipeIds)) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(product.isAvailable
                                  ? '${product.name} đã hết hàng'
                                  : '${product.name} đang tạm ngưng bán'),
                              backgroundColor: _kRed,
                              behavior: SnackBarBehavior.floating));
                          return;
                        }
                        notifier.increaseQty(line.lineId);
                      }
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // Subtotal (tổng tiền dòng = đơn giá × số lượng)
          Text(
            fmtVnd(line.subtotal.toInt()),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: _kNavy,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ITEM NOTE SHEET — Ghi chú per-item (bottom sheet thay AlertDialog)
// ─────────────────────────────────────────────────────────────────────────────
void _openItemNoteSheet(
  BuildContext context,
  CartNotifier notifier,
  CartLine line,
) {
  HapticFeedback.selectionClick();
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ItemNoteSheet(
      productName: line.productName,
      initialNote: line.note ?? '',
      onSave: (note) {
        notifier.setItemNote(line.lineId, note.isEmpty ? null : note);
      },
      onClear: () => notifier.setItemNote(line.lineId, null),
    ),
  );
}

class _ItemNoteSheet extends StatefulWidget {
  final String productName, initialNote;
  final ValueChanged<String> onSave;
  final VoidCallback onClear;
  const _ItemNoteSheet({
    required this.productName,
    required this.initialNote,
    required this.onSave,
    required this.onClear,
  });
  @override
  State<_ItemNoteSheet> createState() => _ItemNoteSheetState();
}

class _ItemNoteSheetState extends State<_ItemNoteSheet> {
  late final TextEditingController _ctrl;
  static const _suggestions = [
    'Không hành',
    'Ít đường',
    'Ít đá',
    'Không đá',
    'Thêm sauce',
    'Chín kỹ',
    'Không cay',
    'Thêm phần',
  ];

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialNote);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: _kBorder,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),

            // Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _kOrange.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.notes_rounded,
                      color: _kOrange,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Ghi chú món',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: _kInk,
                            letterSpacing: -0.3,
                          ),
                        ),
                        Text(
                          widget.productName,
                          style: const TextStyle(fontSize: 12, color: _kMuted),
                        ),
                      ],
                    ),
                  ),
                  if (widget.initialNote.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        widget.onClear();
                        Navigator.pop(context);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: _kRed.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'Xóa',
                          style: TextStyle(
                            fontSize: 12,
                            color: _kRed,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Quick suggest chips
            SizedBox(
              height: 34,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _suggestions.length,
                itemBuilder: (_, i) {
                  final s = _suggestions[i];
                  return GestureDetector(
                    onTap: () {
                      final cur = _ctrl.text;
                      _ctrl.text = cur.isEmpty ? s : '$cur, $s';
                      _ctrl.selection = TextSelection.fromPosition(
                        TextPosition(offset: _ctrl.text.length),
                      );
                    },
                    child: Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _kBg,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: _kBorder),
                      ),
                      child: Text(
                        s,
                        style: const TextStyle(
                          fontSize: 12,
                          color: _kInk,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),

            // Input field
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _ctrl,
                autofocus: true,
                maxLines: 2,
                style: const TextStyle(fontSize: 14, color: _kInk),
                decoration: InputDecoration(
                  hintText: 'Vd: không hành, thêm sauce...',
                  hintStyle: TextStyle(color: _kMuted.withValues(alpha: 0.7)),
                  filled: true,
                  fillColor: _kBg,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: _kBorder),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: _kNavy, width: 1.5),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: _kBorder),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Save button
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: () {
                    widget.onSave(_ctrl.text.trim());
                    Navigator.pop(context);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    'Lưu ghi chú',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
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
class _QBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _QBtn({required this.icon, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () {
      HapticFeedback.selectionClick();
      onTap();
    },
    child: Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 18, color: color),
    ),
  );
}

String _fmtStatic(int v) => fmtMoney(v.toDouble());

// ─────────────────────────────────────────────────────────────────────────────
// CUSTOMER PICKER ROW — Tìm khách hàng trong giỏ hàng POS
// ─────────────────────────────────────────────────────────────────────────────
class _CustomerPickerRow extends ConsumerStatefulWidget {
  final CartState cart;
  const _CustomerPickerRow({required this.cart});

  @override
  ConsumerState<_CustomerPickerRow> createState() => _CustomerPickerRowState();
}

class _CustomerPickerRowState extends ConsumerState<_CustomerPickerRow> {
  final _phoneCtrl = TextEditingController();
  bool _searching = false;

  @override
  void dispose() {
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final phone = _phoneCtrl.text.trim();
    if (phone.length < 9) return;
    setState(() => _searching = true);
    try {
      final sb = Supabase.instance.client;
      final session = ref.read(sessionProvider);
      final storeId = session?.storeId;
      if (storeId == null) return;

      final res = await sb
          .from('customers')
          .select(
            'id, name, loyalty_pts, real_balance, bonus_balance, bonus_cap_pct, bonus_expires_at',
          )
          .eq('store_id', storeId)
          .eq('phone', phone)
          .eq('is_deleted', false)
          .maybeSingle();

      if (res != null && mounted) {
        final expiresAt = res['bonus_expires_at'] != null
            ? DateTime.tryParse(res['bonus_expires_at'] as String)
            : null;
        ref
            .read(cartProvider.notifier)
            .setCustomer(
              res['id'] as String,
              res['name'] as String? ?? phone,
              (res['loyalty_pts'] as num?)?.toDouble() ?? 0,
              walletReal: (res['real_balance'] as num?)?.toDouble() ?? 0,
              walletBonus: (res['bonus_balance'] as num?)?.toDouble() ?? 0,
              bonusCapPct: (res['bonus_cap_pct'] as num?)?.toInt() ?? 15,
              bonusExpiresAt: expiresAt,
            );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không tìm thấy khách hàng'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e, st) {
      AppLogger.error('pos_screen', 'Tra cứu khách hàng thất bại: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tra cứu khách hàng thất bại. Hãy chụp lại báo chủ app.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = widget.cart;
    final hasCustomer = cart.customerId != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: hasCustomer ? _buildCustomerCard(cart) : _buildSearchRow(),
    );
  }

  Widget _buildSearchRow() => Row(
    children: [
      Expanded(
        child: SizedBox(
          height: 42,
          child: TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            style: const TextStyle(fontSize: 13, color: _kInk),
            onSubmitted: (_) => _lookup(),
            decoration: InputDecoration(
              hintText: 'SĐT khách hàng (tích điểm)...',
              hintStyle: const TextStyle(fontSize: 12, color: _kMuted),
              prefixIcon: const Icon(
                Icons.person_search_rounded,
                size: 16,
                color: _kMuted,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              filled: true,
              fillColor: _kBg,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _kBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _kBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _kNavy, width: 1.5),
              ),
            ),
          ),
        ),
      ),
      const SizedBox(width: 8),
      GestureDetector(
        onTap: _searching ? null : _lookup,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: _kNavy,
            borderRadius: BorderRadius.circular(12),
          ),
          child: _searching
              ? const Padding(
                  padding: EdgeInsets.all(10),
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                )
              : const Icon(Icons.search_rounded, color: Colors.white, size: 20),
        ),
      ),
    ],
  );

  Widget _buildCustomerCard(CartState cart) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xFFE8F5E9),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
        color: const Color(0xFF4CAF50).withValues(alpha: 0.40),
      ),
    ),
    child: Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: const Color(0xFF2E7D32).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(
            Icons.stars_rounded,
            color: Color(0xFF2E7D32),
            size: 18,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                cart.customerName ?? '',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1B5E20),
                ),
              ),
              Row(
                children: [
                  Text(
                    '${cart.loyaltyPtsAvailable.toInt()} điểm',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF388E3C),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (cart.hasWallet) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2E7D32).withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Ví: ${fmtVnd(cart.walletTotal.toInt())}',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF2E7D32),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        GestureDetector(
          onTap: () {
            ref.read(cartProvider.notifier).clearCustomer();
            _phoneCtrl.clear();
          },
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: const Color(0xFF2E7D32).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.close_rounded,
              size: 14,
              color: Color(0xFF2E7D32),
            ),
          ),
        ),
      ],
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// QUICK ADD PRODUCT SHEET
// ─────────────────────────────────────────────────────────────────────────────
class _QuickAddProductSheet extends StatefulWidget {
  final String prefillName;
  final List<String>? initialCustomCategories;
  final Future<void> Function(
    String name,
    double price,
    double costPrice,
    String category,
    String unit,
  )
  onSaved;

  const _QuickAddProductSheet({
    required this.prefillName,
    this.initialCustomCategories,
    required this.onSaved,
  });

  @override
  State<_QuickAddProductSheet> createState() => _QuickAddProductSheetState();
}

class _QuickAddProductSheetState extends State<_QuickAddProductSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  final _priceCtrl = TextEditingController();
  final _costCtrl = TextEditingController();
  final _catCtrl = TextEditingController();
  final _unitCtrl = TextEditingController(text: 'phần');
  List<String> _customCats = [];
  bool _saving = false;
  double _previewPrice = 0;

  static const _kNavy = Color(0xFF1E1C5E);
  static const _kNavyL = Color(0xFF2D2B8A);
  static const _kOrange = Color(0xFFE85D20);
  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted = Color(0xFF9E9085);
  static const _kBg = Color(0xFFFAF7F2);

  // Common categories để gợi ý
  static const _cats = ['Đồ ăn', 'Đồ uống', 'Tráng miệng', 'Combo', 'Khác'];
  static const _units = ['phần', 'ly', 'tô', 'cái', 'hộp', 'lon', 'chai', 'gói', 'kg', 'g', 'ml', 'lít'];

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.prefillName);
    _priceCtrl.addListener(() {
      final val = double.tryParse(_priceCtrl.text.replaceAll(',', '')) ?? 0;
      setState(() => _previewPrice = val);
    });

    final set = <String>{};
    if (widget.initialCustomCategories != null) {
      set.addAll(widget.initialCustomCategories!);
    }
    _customCats = set.toList();
    _loadPersistedCustomCategories();
  }

  Future<void> _loadPersistedCustomCategories() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storeId = prefs.getString('auth_store_id') ?? 'default';
      final saved = prefs.getStringList('custom_categories_$storeId') ?? [];
      if (saved.isNotEmpty && mounted) {
        setState(() {
          final set = _customCats.toSet()..addAll(saved);
          _customCats = set.toList();
        });
      }
    } catch (e) {
      debugPrint('[_QuickAddProductSheet] _loadPersistedCustomCategories error: $e');
    }
  }

  Future<void> _persistCustomCategories() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storeId = prefs.getString('auth_store_id') ?? 'default';
      await prefs.setStringList('custom_categories_$storeId', _customCats);
    } catch (e) {
      debugPrint('[_QuickAddProductSheet] _persistCustomCategories error: $e');
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _costCtrl.dispose();
    _catCtrl.dispose();
    _unitCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Header gradient ──────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [_kNavy, _kNavyL],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: Column(
                children: [
                  // Handle
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.add_box_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Thêm sản phẩm mới',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      // Live price preview
                      if (_previewPrice > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: _kOrange,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${_fmtPrice(_previewPrice)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),

            // ── Form ─────────────────────────────────────────────────
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Tên sản phẩm
                      _FormField(
                        ctrl: _nameCtrl,
                        label: 'Tên sản phẩm *',
                        icon: Icons.restaurant_menu_rounded,
                        color: _kNavy,
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Vui lòng nhập tên'
                            : null,
                      ),
                      const SizedBox(height: 12),

                      // Giá bán + giá vốn side by side
                      Row(
                        children: [
                          Expanded(
                            child: _FormField(
                              ctrl: _priceCtrl,
                              label: 'Giá bán (đ)',
                              icon: Icons.sell_rounded,
                              color: _kOrange,
                              keyboard: TextInputType.number,
                              validator: (v) {
                                final val = double.tryParse(
                                  (v ?? '').replaceAll(',', ''),
                                );
                                if (val == null || val <= 0) {
                                  return 'Nhập giá > 0';
                                }
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _FormField(
                              ctrl: _costCtrl,
                              label: 'Giá vốn (đ)',
                              icon: Icons.shopping_basket_rounded,
                              color: _kMuted,
                              keyboard: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Danh mục — quick chips
                      const Text(
                        'Danh mục',
                        style: TextStyle(
                          fontSize: 12,
                          color: _kMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ..._cats.map((c) {
                            final sel = _catCtrl.text == c;
                            return GestureDetector(
                              onTap: () =>
                                  setState(() => _catCtrl.text = sel ? '' : c),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: sel
                                      ? _kNavy
                                      : _kNavy.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: sel ? _kNavy : _kBorder,
                                  ),
                                ),
                                child: Text(
                                  c,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: sel ? Colors.white : _kMuted,
                                  ),
                                ),
                              ),
                            );
                          }),
                          ..._customCats.map((c) {
                            final sel = _catCtrl.text == c;
                            return GestureDetector(
                              onTap: () =>
                                  setState(() => _catCtrl.text = sel ? '' : c),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: sel
                                      ? const Color(0xFF7C3AED)
                                      : const Color(0xFF7C3AED).withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: sel ? const Color(0xFF7C3AED) : _kBorder,
                                  ),
                                ),
                                child: Text(
                                  c,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: sel ? Colors.white : _kMuted,
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Đơn vị — quick chips
                      const Text(
                        'Đơn vị',
                        style: TextStyle(
                          fontSize: 12,
                          color: _kMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _units.map((u) {
                          final sel = _unitCtrl.text == u;
                          return GestureDetector(
                            onTap: () => setState(() => _unitCtrl.text = u),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: sel
                                    ? _kOrange
                                    : _kOrange.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: sel ? _kOrange : _kBorder,
                                ),
                              ),
                              child: Text(
                                u,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: sel ? Colors.white : _kMuted,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 20),

                      // Save button
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: ElevatedButton.icon(
                          onPressed: _saving ? null : _save,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _kNavy,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: _saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.add_circle_rounded),
                          label: Text(
                            _saving ? 'Đang thêm...' : 'Thêm vào thực đơn',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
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

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final price = double.tryParse(_priceCtrl.text.replaceAll(',', '')) ?? 0;
    final costPrice = double.tryParse(_costCtrl.text.replaceAll(',', '')) ?? 0;
    final selectedCat = _catCtrl.text.trim();
    if (selectedCat.isNotEmpty && !const ['Đồ ăn', 'Đồ uống', 'Tráng miệng', 'Combo', 'Khác'].contains(selectedCat)) {
      if (!_customCats.contains(selectedCat)) {
        _customCats.add(selectedCat);
      }
      await _persistCustomCategories();
    }
    await widget.onSaved(
      _nameCtrl.text.trim(),
      price,
      costPrice,
      selectedCat,
      _unitCtrl.text.trim(),
    );
    if (mounted) setState(() => _saving = false);
  }

  String _fmtPrice(double v) => fmtMoney(v);
}

// ─────────────────────────────────────────────────────────────────────────────
// FORM FIELD HELPER (dùng trong _QuickAddProductSheet)
// ─────────────────────────────────────────────────────────────────────────────
class _FormField extends StatelessWidget {
  final TextEditingController ctrl;
  final String label;
  final IconData icon;
  final Color color;
  final String? Function(String?)? validator;
  final TextInputType? keyboard;

  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted = Color(0xFF9E9085);
  static const _kBg = Color(0xFFFAF7F2);

  const _FormField({
    required this.ctrl,
    required this.label,
    required this.icon,
    required this.color,
    this.validator,
    this.keyboard,
  });

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: ctrl,
    validator: validator,
    keyboardType: keyboard,
    decoration: InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: _kMuted, fontSize: 13),
      prefixIcon: Icon(icon, color: color, size: 18),
      filled: true,
      fillColor: _kBg,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// CUSTOMER PICKER SHEET — Chọn khách hàng cho đơn POS
// ─────────────────────────────────────────────────────────────────────────────
class _CustomerPickerSheet extends ConsumerStatefulWidget {
  final void Function(
    String id,
    String name,
    double pts, {
    double walletReal,
    double walletBonus,
    int bonusCapPct,
    DateTime? bonusExpiresAt,
  })
  onSelect;

  const _CustomerPickerSheet({required this.onSelect});

  @override
  ConsumerState<_CustomerPickerSheet> createState() =>
      _CustomerPickerSheetState();
}

class _CustomerPickerSheetState extends ConsumerState<_CustomerPickerSheet> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  static const _kNavy = Color(0xFF1E1C5E);
  static const _kGold = Color(0xFFF9A825);
  static const _kMuted = Color(0xFF9E9085);
  static const _kBorder = Color(0xFFE0D8CC);
  static const _kBg = Color(0xFFFAF7F2);

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Dùng provider cố định (không tạo inline) để tránh rebuild vô hạn
    final customersAsync = ref.watch(_loyaltyCustomersForPickerProvider);

    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            decoration: const BoxDecoration(
              color: _kNavy,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(
                      Icons.person_search_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      'Chọn khách hàng',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white70,
                        size: 20,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Search
                Container(
                  height: 42,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v),
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Tìm tên, số điện thoại...',
                      hintStyle: const TextStyle(
                        color: Colors.white54,
                        fontSize: 13,
                      ),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        color: Colors.white54,
                        size: 18,
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Customer list
          Expanded(
            child: customersAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) =>
                  const Center(child: Text('Không thể tải danh sách')),
              data: (customers) {
                final filtered = _query.isEmpty
                    ? customers
                    : customers.where((c) {
                        final q = _query.toLowerCase();
                        return c.name.toLowerCase().contains(q) ||
                            (c.phone ?? '').contains(q);
                      }).toList();

                if (filtered.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.person_off_rounded,
                          size: 48,
                          color: _kMuted.withValues(alpha: 0.5),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Không tìm thấy khách hàng',
                          style: TextStyle(color: _kMuted, fontSize: 14),
                        ),
                      ],
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 16,
                  ),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: _kBorder),
                  itemBuilder: (_, i) {
                    final c = filtered[i];
                    final pts = c.loyaltyPts;
                    final hasWallet = c.realBalance > 0 || c.bonusBalance > 0;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      leading: CircleAvatar(
                        backgroundColor: _kNavy.withValues(alpha: 0.1),
                        child: Text(
                          c.name.isNotEmpty ? c.name[0].toUpperCase() : '?',
                          style: const TextStyle(
                            color: _kNavy,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      title: Text(
                        c.name,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: _kNavy,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.phone ?? 'Chưa có SĐT',
                            style: const TextStyle(
                              fontSize: 12,
                              color: _kMuted,
                            ),
                          ),
                          if (hasWallet)
                            Text(
                              '💳 Ví: ${c.realBalance.toInt()} + ${c.bonusBalance.toInt()} bonus',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF1E1C5E),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                      trailing: pts > 0
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: _kGold.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.stars_rounded,
                                    color: _kGold,
                                    size: 14,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${pts.toInt()}đ',
                                    style: const TextStyle(
                                      color: _kGold,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : null,
                      onTap: () => widget.onSelect(
                        c.id,
                        c.name,
                        pts,
                        walletReal: c.realBalance,
                        walletBonus: c.bonusBalance,
                        bonusCapPct: c.bonusCapPct,
                        bonusExpiresAt: c.bonusExpiresAt,
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TABLE CHIP — Dim + tooltip khi module Bàn chưa bật
// ─────────────────────────────────────────────────────────────────────────────
class _TableChip extends ConsumerWidget {
  final String? tableName;
  final VoidCallback onTap;
  final VoidCallback onClear;
  const _TableChip({
    required this.tableName,
    required this.onTap,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTableActive = ref.watch(tableModuleActiveProvider);
    final hasTable = tableName != null;

    final chip = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: !isTableActive
            ? Colors.white.withValues(alpha: 0.05)
            : hasTable
            ? const Color(0xFF3B82F6).withValues(alpha: 0.20)
            : Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: !isTableActive
              ? Colors.white.withValues(alpha: 0.12)
              : hasTable
              ? const Color(0xFF60A5FA)
              : Colors.white.withValues(alpha: 0.25),
        ),
      ),
      child: Opacity(
        opacity: isTableActive ? 1.0 : 0.38,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasTable
                  ? Icons.table_restaurant_rounded
                  : Icons.table_restaurant_outlined,
              color: hasTable && isTableActive
                  ? const Color(0xFF60A5FA)
                  : Colors.white60,
              size: 15,
            ),
            const SizedBox(width: 5),
            Text(
              hasTable ? tableName! : 'Chọn bàn',
              style: TextStyle(
                color: hasTable && isTableActive
                    ? const Color(0xFF60A5FA)
                    : Colors.white60,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );

    if (!isTableActive) {
      return Tooltip(
        message: 'Cần bật Module Bàn trong Modules trước',
        preferBelow: true,
        triggerMode: TooltipTriggerMode.tap,
        showDuration: const Duration(seconds: 4),
        child: chip,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(onTap: onTap, child: chip),
        if (hasTable) ...[
          const SizedBox(width: 4),
          GestureDetector(
            onTap: onClear,
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.10),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.close_rounded,
                color: Colors.white54,
                size: 13,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TABLE PICKER SHEET — Chọn bàn từ danh sách DB
// ─────────────────────────────────────────────────────────────────────────────
// Provider cố định (trước đây tạo StreamProvider mới trong build → mỗi lần dựng lại mở luồng mới, không giải phóng).
final _posTablePickerProvider = StreamProvider.autoDispose(
    (ref) => ref.watch(banRepositoryProvider).watchAllTables());

class _TablePickerSheet extends ConsumerWidget {
  final void Function(String id, String name) onSelect;
  const _TablePickerSheet({required this.onSelect});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tablesAsync = ref.watch(_posTablePickerProvider
    );
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 12, bottom: 16),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.black12,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Chọn bàn',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: _kNavy,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 320,
            child: tablesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, st) {
                AppLogger.error('pos_screen', 'Tải danh sách bàn thất bại: $e', e, st);
                return const Center(
                  child: Text('Tải danh sách bàn thất bại. Hãy chụp lại báo chủ app.'),
                );
              },
              data: (tables) {
                final activeTables = tables.where((t) => t.isActive).toList();
                if (activeTables.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.table_restaurant_rounded,
                          size: 48,
                          color: Colors.black26,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Chưa có bàn nào',
                          style: TextStyle(color: Colors.grey.shade500),
                        ),
                      ],
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: activeTables.length,
                  itemBuilder: (_, i) {
                    final t = activeTables[i];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: _kNavy.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.table_restaurant_rounded,
                          color: _kNavy,
                          size: 20,
                        ),
                      ),
                      title: Text(
                        t.label,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: _kNavy,
                        ),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      onTap: () => onSelect(t.id, t.label),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// POS KITCHEN SEND BUTTON — Dim + tooltip khi module Bep chua bat
// ─────────────────────────────────────────────────────────────────────────────
/// Nút "Gửi bếp" cho giỏ hàng cố định bên phải (bố cục rộng). Cùng logic với [_PosKitchenSendBtn].
class _PanelKitchenSendBtn extends ConsumerWidget {
  final VoidCallback onPressed;
  const _PanelKitchenSendBtn({required this.onPressed});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isKitchenActive = ref.watch(posKitchenModuleActiveProvider);
    final cart = ref.watch(cartProvider);
    final unsentCount = cart.lines
        .where((l) => !cart.isLineSent(l.lineId))
        .fold(0, (s, l) => s + l.quantity.toInt());
    final allSent = cart.lines.isNotEmpty && unsentCount == 0;
    final sending = ref.watch(posKitchenSendingProvider);
    final enabled =
        isKitchenActive && !allSent && !cart.isProcessing && !sending;

    final button = SizedBox(
        width: double.infinity,
        height: 46,
        child: OutlinedButton.icon(
            onPressed: enabled ? onPressed : null,
            icon: const Icon(Icons.local_fire_department_rounded, size: 18),
            label: Text(
                sending
                    ? 'Đang gửi bếp…'
                    : allSent
                        ? 'Đã gửi bếp hết'
                        : 'Gửi bếp ($unsentCount món)',
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            style: OutlinedButton.styleFrom(
                foregroundColor: _kOrange,
                side: BorderSide(
                    color: _kOrange.withValues(alpha: enabled ? 1 : 0.3)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)))));
    if (!isKitchenActive) {
      return Tooltip(
          message: 'Cần bật module Bếp trong Modules trước',
          triggerMode: TooltipTriggerMode.tap,
          child: button);
    }
    return button;
  }
}

class _PosKitchenSendBtn extends ConsumerWidget {
  final VoidCallback onPressed;
  const _PosKitchenSendBtn({required this.onPressed});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isKitchenActive = ref.watch(posKitchenModuleActiveProvider);
    final cart = ref.watch(cartProvider);

    // Đếm số món CHƯA gửi bếp
    final unsentCount = cart.lines
        .where((l) => !cart.isLineSent(l.lineId))
        .fold(0, (s, l) => s + l.quantity.toInt());
    final allSent = cart.lines.isNotEmpty && unsentCount == 0;

    final btn = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isKitchenActive && !allSent
            ? Colors.white.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isKitchenActive && !allSent
              ? Colors.white.withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.10),
        ),
      ),
      child: Opacity(
        opacity: (isKitchenActive && !allSent) ? 1.0 : 0.35,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.local_fire_department_rounded,
              color: Colors.white,
              size: 16,
            ),
            const SizedBox(width: 4),
            Text(
              allSent
                  ? 'Đã gửi hết'
                  : 'Bếp${unsentCount > 0 ? ' ($unsentCount)' : ''}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );

    if (!isKitchenActive) {
      return Tooltip(
        message: 'Cần bật module Bếp trong Modules trước',
        preferBelow: false,
        triggerMode: TooltipTriggerMode.tap,
        showDuration: const Duration(seconds: 4),
        child: btn,
      );
    }

    // Disable khi tất cả đã gửi hết hoặc đang gửi dở
    if (allSent || ref.watch(posKitchenSendingProvider)) return btn;

    return GestureDetector(onTap: onPressed, child: btn);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// LOCATION SELECTOR — "Phuc vu tai:" row ro rang hon chip don gian
// Hien thi: [📦 Mang di] hoac [🪑 Ban X  x]
// Neu module Ban tat: chi hien Mang di, an nut chon ban
// ─────────────────────────────────────────────────────────────────────────────
class _LocationSelector extends ConsumerWidget {
  final String? tableName;
  final VoidCallback onPickTable;
  final VoidCallback onClearTable;

  const _LocationSelector({
    required this.tableName,
    required this.onPickTable,
    required this.onClearTable,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTableActive = ref.watch(tableModuleActiveProvider);
    final hasTable = tableName != null;

    return Row(
      children: [
        // Label
        const Text(
          'Phuc vu tai:',
          style: TextStyle(
            color: Color(0x99FFFFFF),
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
          ),
        ),
        const SizedBox(width: 8),

        // [Ban X] pill khi da chon ban
        if (hasTable) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFF3B82F6).withValues(alpha: 0.20),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF60A5FA)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.table_restaurant_rounded,
                  color: Color(0xFF93C5FD),
                  size: 13,
                ),
                const SizedBox(width: 5),
                Text(
                  tableName!,
                  style: const TextStyle(
                    color: Color(0xFF93C5FD),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: onClearTable,
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.10),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.close_rounded,
                color: Colors.white54,
                size: 13,
              ),
            ),
          ),
        ] else ...[
          // [Mang di] default pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.shopping_bag_outlined,
                  color: Colors.white70,
                  size: 13,
                ),
                SizedBox(width: 5),
                Text('Mang đi',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],

        // Nut "+ Them ban" (chi hien khi module Ban bat)
        if (isTableActive && !hasTable) ...[
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onPickTable,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.20),
                  style: BorderStyle.solid,
                ),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, color: Colors.white54, size: 13),
                  SizedBox(width: 4),
                  Text(
                    'Phuc vu tai ban',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// INLINE LOCATION CHIP — Compact version nằm trong info row
// Chi hien khi module Ban dang bat
// ─────────────────────────────────────────────────────────────────────────────
class _InlineLocationChip extends ConsumerWidget {
  final String? tableName;
  final VoidCallback onPickTable;
  final VoidCallback onClearTable;

  const _InlineLocationChip({
    required this.tableName,
    required this.onPickTable,
    required this.onClearTable,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTableActive = ref.watch(tableModuleActiveProvider);
    if (!isTableActive) return const SizedBox.shrink();

    final hasTable = tableName != null;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 6),
        GestureDetector(
          onTap: hasTable ? null : onPickTable,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: hasTable
                  ? const Color(0xFF3B82F6).withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: hasTable
                    ? const Color(0xFF60A5FA).withValues(alpha: 0.7)
                    : Colors.white.withValues(alpha: 0.18),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  hasTable
                      ? Icons.table_restaurant_rounded
                      : Icons.add_location_alt_rounded,
                  color: hasTable ? const Color(0xFF93C5FD) : Colors.white54,
                  size: 12,
                ),
                const SizedBox(width: 4),
                Text(
                  hasTable ? tableName! : 'Chon ban',
                  style: TextStyle(
                    color: hasTable ? const Color(0xFF93C5FD) : Colors.white54,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (hasTable) ...[
          const SizedBox(width: 2),
          GestureDetector(
            onTap: onClearTable,
            child: const Icon(
              Icons.close_rounded,
              color: Colors.white38,
              size: 13,
            ),
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// POS KITCHEN SEND HINT — Inline hint o info row khi module Bep dang bat
// ─────────────────────────────────────────────────────────────────────────────
class _PosKitchenSendHint extends ConsumerWidget {
  const _PosKitchenSendHint();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isActive = ref.watch(posKitchenModuleActiveProvider);
    if (!isActive) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFE85D20).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: const Color(0xFFE85D20).withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.local_fire_department_rounded,
            color: Color(0xFFE85D20),
            size: 12,
          ),
          SizedBox(width: 4),
          Text('Bếp sẵn sàng',
            style: TextStyle(
              color: Color(0xFFE85D20),
              fontSize: 10,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// QUICK NOTE SHEET — Long press sản phẩm → thêm kèm ghi chú
// ─────────────────────────────────────────────────────────────────────────────
// ─────────────────────────────────────────────────────────────────────────────
// POS ADD ITEMS SHEET — Long press → thêm mon + ghi chu (giống Modules Bàn)
// ─────────────────────────────────────────────────────────────────────────────
/// Món bán được ở quầy: không tạm ngưng bán, và nếu có đặt tồn tối thiểu thì còn tồn (món bán theo công
/// thức trong [recipeIds] không xét tồn của chính món).
bool posProductSellable(ProductModel p, [Set<String> recipeIds = const {}]) =>
    p.isAvailable && !(p.stockQty <= 0 && locksOnOwnStock(p, recipeIds));

class _PosAddItemsSheet extends ConsumerStatefulWidget {
  final String? focusProductId; // scroll tới món này khi mở (từ long press)
  const _PosAddItemsSheet({this.focusProductId});

  @override
  ConsumerState<_PosAddItemsSheet> createState() => _PosAddItemsSheetState();
}

class _PosAddItemsSheetState extends ConsumerState<_PosAddItemsSheet> {
  final Map<String, int> _selected = {};
  final Map<String, TextEditingController> _noteCtrls = {};
  String _search = '';

  static const _kNavy = Color(0xFF1E1C5E);
  static const _kOrange = Color(0xFFE85D20);
  static const _kMuted = Color(0xFF9E9085);
  static const _kBg = Color(0xFFFAF7F2);

  @override
  void dispose() {
    for (final c in _noteCtrls.values) c.dispose();
    super.dispose();
  }

  String _fmt(double amount) => _fmtStatic(amount.toInt());

  void _confirm(List<ProductModel> products) {
    if (_selected.isEmpty) {
      Navigator.pop(context);
      return;
    }
    final notifier = ref.read(cartProvider.notifier);
    final recipeIds = ref.read(recipeProductIdsProvider).value ?? const <String>{};
    for (final entry in _selected.entries) {
      final product = products.firstWhere((p) => p.id == entry.key);
      if (!posProductSellable(product, recipeIds)) continue; // vừa bị tắt bán / hết tồn khi đang chọn
      final qty = entry.value.toDouble();
      final note = _noteCtrls[entry.key]?.text.trim();
      if (note != null && note.isNotEmpty) {
        notifier.addProductWithNote(product, qty: qty, note: note);
      } else {
        notifier.addProduct(product, qty: qty);
      }
    }
    HapticFeedback.lightImpact();
    final total = _selected.values.fold(0, (s, v) => s + v);
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(
              Icons.add_shopping_cart_rounded,
              color: Colors.white,
              size: 16,
            ),
            const SizedBox(width: 8),
            Text('Đã thêm $total món vào giỏ'),
          ],
        ),
        backgroundColor: _kNavy,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 100),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final productsAsync = ref.watch(posProductsProvider);

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      builder: (_, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: _kBg,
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
            // Search
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                onChanged: (v) => setState(() => _search = v),
                style: TextStyle(color: _kNavy, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Tìm sản phẩm...',
                  hintStyle: TextStyle(
                    color: _kNavy.withValues(alpha: 0.4),
                    fontSize: 14,
                  ),
                  prefixIcon: const Icon(Icons.search_rounded, color: _kNavy),
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: _kNavy.withValues(alpha: 0.15),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: _kNavy.withValues(alpha: 0.15),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: _kNavy),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Product list
            Expanded(
              child: productsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, st) {
                  AppLogger.error('pos_screen', 'Tải danh sách món thất bại: $e', e, st);
                  return const Center(
                    child: Text('Tải danh sách món thất bại. Hãy chụp lại báo chủ app.'),
                  );
                },
                data: (products) {
                        // Chỉ món bán được: bỏ món tạm ngưng bán / hết tồn (cùng quy tắc với lưới món).
                  final recipeIds =
                      ref.watch(recipeProductIdsProvider).value ?? const <String>{};
                  final prodList = (products as List).cast<ProductModel>()
                            .where((p) => posProductSellable(p, recipeIds))
                            .toList();
                  final filtered = _search.isEmpty
                      ? prodList
                      : prodList
                            .where((p) => p.name.containsSearch(_search))
                            .toList();

                  if (filtered.isEmpty) {
                    return Center(
                      child: Text(
                        'Không tìm thấy sản phẩm',
                        style: TextStyle(color: _kNavy.withValues(alpha: 0.5)),
                      ),
                    );
                  }

                  return ListView.builder(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, i) {
                      final p = filtered[i];
                      final qty = _selected[p.id] ?? 0;
                      _noteCtrls.putIfAbsent(
                        p.id,
                        () => TextEditingController(),
                      );

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: qty > 0
                              ? _kNavy.withValues(alpha: 0.06)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: qty > 0
                                ? _kNavy.withValues(alpha: 0.2)
                                : Colors.transparent,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                14,
                                10,
                                14,
                                10,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          p.name,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: _kNavy,
                                            fontSize: 14,
                                          ),
                                        ),
                                        Text(
                                          _fmt(p.sellPrice),
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: _kNavy.withValues(
                                              alpha: 0.6,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  // Qty stepper
                                  Row(
                                    children: [
                                      if (qty > 0)
                                        GestureDetector(
                                          onTap: () => setState(() {
                                            if (qty <= 1)
                                              _selected.remove(p.id);
                                            else
                                              _selected[p.id] = qty - 1;
                                          }),
                                          child: Container(
                                            width: 32,
                                            height: 32,
                                            decoration: BoxDecoration(
                                              color: _kNavy.withValues(
                                                alpha: 0.1,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: const Icon(
                                              Icons.remove_rounded,
                                              size: 16,
                                              color: _kNavy,
                                            ),
                                          ),
                                        ),
                                      if (qty > 0)
                                        SizedBox(
                                          width: 36,
                                          child: Text(
                                            '$qty',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 16,
                                              color: _kNavy,
                                            ),
                                          ),
                                        ),
                                      GestureDetector(
                                        onTap: () => setState(
                                          () => _selected[p.id] = qty + 1,
                                        ),
                                        child: Container(
                                          width: 36,
                                          height: 36,
                                          decoration: BoxDecoration(
                                            color: _kNavy,
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.add_rounded,
                                            size: 18,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            // Note field — chỉ hiện khi qty > 0
                            if (qty > 0)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  0,
                                  14,
                                  10,
                                ),
                                child: TextField(
                                  controller: _noteCtrls[p.id],
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: _kNavy,
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText:
                                        'Ghi chú bếp (vd: ít rau, không cay)',
                                    hintStyle: TextStyle(
                                      fontSize: 12,
                                      color: _kNavy.withValues(alpha: 0.4),
                                    ),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: BorderSide(
                                        color: _kNavy.withValues(alpha: 0.2),
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: const BorderSide(
                                        color: _kNavy,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),

            // Confirm button
            productsAsync.when(
              data: (products) {
                final count = _selected.values.fold(0, (s, v) => s + v);
                return Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  color: Colors.white,
                  child: SafeArea(
                    child: SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton(
                        onPressed: () => _confirm(products),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: count > 0 ? _kNavy : _kMuted,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          elevation: 0,
                        ),
                        child: Text(
                          count > 0 ? 'Thêm $count món vào giỏ' : 'Chọn món',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              loading: () => const SizedBox(height: 80),
              error: (_, __) => const SizedBox(height: 80),
            ),
          ],
        ),
      ),
    );
  }
}

class _KitchenConfirmSheet extends StatefulWidget {
  final CartState cart;
  final Future<void> Function(
    String? kitchenNote,
    Map<String, String> itemNotes,
  )
  onConfirm;
  const _KitchenConfirmSheet({required this.cart, required this.onConfirm});

  @override
  State<_KitchenConfirmSheet> createState() => _KitchenConfirmSheetState();
}

class _KitchenConfirmSheetState extends State<_KitchenConfirmSheet> {
  // Ghi chú chung cho toàn bộ order
  final _kitchenNoteCtrl = TextEditingController();
  // Ghi chú per-item: key = lineId
  final Map<String, TextEditingController> _itemNoteCtrls = {};
  bool _sending = false;

  static const _kNavy = Color(0xFF1E1C5E);
  static const _kOrange = Color(0xFFE85D20);
  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted = Color(0xFF9E9085);
  static const _kBg = Color(0xFFFAF7F2);
  static const _kInk = Color(0xFF1A1714);

  @override
  void initState() {
    super.initState();
    // Tạo controller cho từng dòng trong giỏ
    for (final line in widget.cart.lines) {
      _itemNoteCtrls[line.lineId] = TextEditingController();
    }
  }

  @override
  void dispose() {
    _kitchenNoteCtrl.dispose();
    for (final c in _itemNoteCtrls.values) c.dispose();
    super.dispose();
  }

  String _fmt(int v) => fmtMoney(v.toDouble());

  @override
  Widget build(BuildContext context) {
    // Đang gửi bếp: không cho đóng bằng nút quay lại / chạm ra ngoài.
    return PopScope(
      canPop: !_sending,
      child: DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      builder: (_, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: _kBg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            // ── Handle + Header ──────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [_kNavy, Color(0xFF2D2B8A)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: _kOrange.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.local_fire_department_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Xác nhận gửi bếp',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Thêm ghi chú nếu cần rồi bấm gửi',
                              style: TextStyle(
                                color: Color(0x99FFFFFF),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // ── Danh sách món — scrollable ───────────────────────────────
            Expanded(
              child: ListView.builder(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                itemCount: widget.cart.lines.length,
                itemBuilder: (_, i) {
                  final line = widget.cart.lines[i];
                  final ctrl = _itemNoteCtrls[line.lineId]!;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _kNavy.withValues(alpha: 0.08)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Tên + qty + giá
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  line.productName,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: _kInk,
                                  ),
                                ),
                              ),
                              Text(
                                '×${line.quantity.toInt()}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: _kNavy.withValues(alpha: 0.5),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${_fmt(line.subtotal.toInt())}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: _kNavy,
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Ô ghi chú per-item (luôn hiện — giống Bàn)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                          child: TextField(
                            controller: ctrl,
                            style: const TextStyle(fontSize: 12, color: _kInk),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Ghi chú bếp (vd: ít rau, không cay)',
                              hintStyle: TextStyle(
                                fontSize: 12,
                                color: _kNavy.withValues(alpha: 0.4),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(
                                  color: _kNavy.withValues(alpha: 0.2),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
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
                      ],
                    ),
                  );
                },
              ),
            ),

            // ── Ghi chú chung + nút gửi ─────────────────────────────────
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              child: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Ghi chú chung cho bếp (tuỳ chọn)',
                      style: TextStyle(
                        fontSize: 12,
                        color: _kMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _kitchenNoteCtrl,
                      maxLines: 1,
                      decoration: InputDecoration(
                        hintText: 'Vd: bàn vội, khách dị ứng hành...',
                        hintStyle: const TextStyle(
                          color: _kMuted,
                          fontSize: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: _kBorder),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: _kBorder),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(
                            color: _kNavy,
                            width: 1.5,
                          ),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        filled: true,
                        fillColor: _kBg,
                        prefixIcon: const Icon(
                          Icons.speaker_notes_outlined,
                          color: _kMuted,
                          size: 16,
                        ),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: Row(
                        children: [
                      // Đóng bảng, không gửi — trước đây chỉ có cách vuốt xuống / nút Quay lại.
                      OutlinedButton(
                        onPressed:
                            _sending ? null : () => Navigator.pop(context),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(96, 50),
                          foregroundColor: _kInk,
                          side: const BorderSide(color: _kBorder),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text(
                          'Huỷ',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _sending
                            ? null
                            : () async {
                                setState(() => _sending = true);
                                // Thu thập ghi chú từng món
                                final itemNotes = <String, String>{};
                                for (final line in widget.cart.lines) {
                                  final note =
                                      _itemNoteCtrls[line.lineId]?.text
                                          .trim() ??
                                      '';
                                  if (note.isNotEmpty)
                                    itemNotes[line.lineId] = note;
                                }
                                final kitchenNote =
                                    _kitchenNoteCtrl.text.trim().isEmpty
                                    ? null
                                    : _kitchenNoteCtrl.text.trim();
                                // Đóng bảng SAU khi gửi xong: trong lúc gửi mà sửa giỏ thì giỏ và bếp lệch nhau.
                                try {
                                  await widget.onConfirm(kitchenNote, itemNotes);
                                } finally {
                                  if (context.mounted) Navigator.pop(context);
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _kOrange,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          elevation: 0,
                        ),
                        icon: _sending
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.local_fire_department_rounded,
                                size: 18,
                              ),
                        label: Text(
                          _sending ? 'Đang gửi...' : 'Gửi bếp ngay',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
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
// RECENT ORDERS SHEET — Đơn hàng gần đây
// ─────────────────────────────────────────────────────────────────────────────
class _RecentOrdersSheet extends ConsumerStatefulWidget {
  const _RecentOrdersSheet();
  @override
  ConsumerState<_RecentOrdersSheet> createState() => _RecentOrdersSheetState();
}

class _RecentOrdersSheetState extends ConsumerState<_RecentOrdersSheet> {
  String? _expandedId;
  // Tạo một lần: trước đây tạo lại mỗi lần build (bấm mở 1 đơn) → mở kênh realtime + tải lại mới.
  late final Stream<List<OrderModel>> _ordersStream =
      ref.read(posRepositoryProvider).watchTodayOrders();

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final isOwner =
        session?.isOwner == true ||
        session?.role == 'owner' ||
        session?.role == 'manager' ||
        session?.role.toLowerCase() == 'quản lý';
    // Nút "Xem bill hôm qua": ai mở được Báo cáo (cùng quy tắc thanh dưới) — kể cả "Quản lý nhà hàng", "Thu ngân".
    final canOpenReport = navTabsForRole(
      session?.role,
      ref.watch(storeRolesProvider).value ?? const [],
      session?.isOwner ?? false,
      ref.watch(userActionPermsProvider).value,
    ).contains(NavTab.report);
    final ordersStream = _ordersStream;

    return Container(
      decoration: const BoxDecoration(
        color: _kBg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.82,
      ),
      child: StreamBuilder<List<OrderModel>>(
        stream: ordersStream,
        builder: (_, snap) {
          final orders = snap.data ?? [];
          return Column(
            children: [
              // Handle + Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 16, 10),
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _kBorder,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(
                          Icons.history_rounded,
                          color: _kNavy,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Đơn gần đây',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: _kInk,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (orders.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: _kOrange.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '${orders.length} đơn',
                              style: const TextStyle(
                                color: _kOrange,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        const Spacer(),
                        if (isOwner && orders.isNotEmpty)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                _fmtV(
                                  orders
                                      .fold(0.0, (s, o) => s + o.totalAmount)
                                      .toInt(),
                                ),
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                  color: _kNavy,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              const Text(
                                'tổng hôm nay',
                                style: TextStyle(fontSize: 9, color: _kMuted),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: _kBorder),

              Expanded(
                child: orders.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.receipt_long_rounded,
                              size: 64,
                              color: _kMuted.withValues(alpha: 0.3),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Chưa có đơn nào hôm nay',
                              style: TextStyle(
                                fontSize: 15,
                                color: _kMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            // Sáng sớm chưa có đơn mà khách hỏi bill tối qua: mở thẳng Báo cáo › Hóa đơn ngày
                            // hôm qua (chỉ ai được xem Báo cáo).
                            if (canOpenReport) ...[
                              const SizedBox(height: 12),
                              TextButton.icon(
                                onPressed: () {
                                  final now = DateTime.now();
                                  ref
                                      .read(reportBillsDayProvider.notifier)
                                      .open(DateTime(now.year, now.month, now.day - 1));
                                  Navigator.of(context).pop();
                                  ref.read(navTabProvider.notifier).goTo(NavTab.report);
                                },
                                icon: const Icon(Icons.receipt_long_rounded, size: 18),
                                label: const Text('Xem bill hôm qua (Báo cáo › Hóa đơn)'),
                              ),
                            ],
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        itemCount: orders.length,
                        itemBuilder: (ctx, i) {
                          final o = orders[i];
                          final expanded = _expandedId == o.id;
                          return _PosOrderCard(
                            order: o,
                            isOwner: isOwner,
                            isExpanded: expanded,
                            onTap: () => setState(
                              () => _expandedId = expanded ? null : o.id,
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ── Order Card ───────────────────────────────────────────────────────────────
class _PosOrderCard extends ConsumerWidget {
  final OrderModel order;
  final bool isOwner, isExpanded;
  final VoidCallback onTap;
  const _PosOrderCard({
    required this.order,
    required this.isOwner,
    required this.isExpanded,
    required this.onTap,
  });

  String _payLabel(String m) => switch (m) {
    'cash' => '💵 Tiền mặt',
    'transfer' => '🏦 Chuyển khoản',
    'card' => '💳 Thẻ',
    _ => m,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dt = parseServerTime(order.createdAt) ?? DateTime.now();
    final t =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isExpanded ? _kNavy.withValues(alpha: 0.35) : _kBorder,
            width: isExpanded ? 1.5 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: order.status == 'completed'
                          ? const Color(0xFF4CAF50)
                          : const Color(0xFFC62828),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          order.orderNumber,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: _kInk,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Wrap(
                          spacing: 8,
                          children: [
                            Text(
                              t,
                              style: const TextStyle(
                                fontSize: 11,
                                color: _kMuted,
                              ),
                            ),
                            Text(
                              _payLabel(order.paymentMethod),
                              style: const TextStyle(
                                fontSize: 11,
                                color: _kMuted,
                              ),
                            ),
                            if (order.customerName != null)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.person_outline_rounded,
                                    size: 11,
                                    color: _kMuted,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    order.customerName!,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: _kMuted,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _fmtV(order.totalAmount.toInt()),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: _kNavy,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Icon(
                        isExpanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: _kMuted,
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Expanded detail
            if (isExpanded)
              FutureBuilder<List<OrderItemModel>>(
                future: ref.read(posRepositoryProvider).getOrderItems(order.id),
                builder: (_, snap) {
                  final items = snap.data ?? [];
                  return Column(
                    children: [
                      const Divider(height: 1, color: _kBorder),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                        child: Column(
                          children: [
                            ...items.map(
                              (item) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 3,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 24,
                                      height: 24,
                                      decoration: BoxDecoration(
                                        color: _kNavy.withValues(alpha: 0.08),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Center(
                                        child: Text(
                                          '${item.quantity.toInt()}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: _kNavy,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.productName,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: _kInk,
                                            ),
                                          ),
                                          // Topping của đơn bàn / QR (giá dòng đã gồm topping).
                                          if (item.extras.isNotEmpty)
                                            Text(
                                              '+ ${item.extras.join(', ')}',
                                              style: const TextStyle(fontSize: 11, color: _kMuted),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      _fmtV(item.subtotal.toInt()),
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: _kInk,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (order.note != null &&
                                order.note!.isNotEmpty) ...[
                              const Divider(height: 16, color: _kBorder),
                              Row(
                                children: [
                                  const Icon(
                                    Icons.notes_rounded,
                                    size: 13,
                                    color: _kOrange,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      order.note!,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: _kOrange,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

String _fmtV(int v) => fmtVnd(v); // dấu chấm như mọi chỗ khác (trước: "387,000 đ")
