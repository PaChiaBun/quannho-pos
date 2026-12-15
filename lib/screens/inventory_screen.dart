import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../core/utils/money_formatter.dart';
import '../core/utils/quantity_formatter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/providers/app_providers.dart';
import '../core/providers/permission_provider.dart';
import '../core/providers/session_provider.dart';
import '../core/repositories/core_product_repository.dart';
import '../core/utils/app_logger.dart';
import 'ban_screen.dart';
import '../modules/quick_notes/quick_notes.dart';
import '../modules/kho/providers/kho_providers.dart';
import '../modules/kho/repository/kho_repository.dart';
import '../modules/kho/screens/receive_stock_sheet.dart';
import '../modules/kho/screens/phieu_nhap_hang_screen.dart';
import '../modules/kho/screens/po_detail_screen.dart';
import '../modules/kho/screens/supplier_list_screen.dart';
import '../core/services/product_image_service.dart';
import '../core/services/staff_service.dart';
import '../core/services/store_auth_service.dart';
import '../modules/topping/topping_group_repository.dart';
import '../core/utils/stagger.dart';
import '../core/utils/server_time.dart';
import '../core/utils/string_utils.dart';

// ─ Màu local ─────────────────────────────────────────────────────────────────
const _kNavy   = Color(0xFF1E1C5E);
const _kNavyL  = Color(0xFF2D2B8A);
const _kOrange = Color(0xFFE85D20);
const _kInk    = Color(0xFF1A1207);
const _kMuted  = Color(0xFF9E9085);
const _kBg     = Color(0xFFFAF7F2);
const _kGreen  = Color(0xFF2E7D32);
const _kRed    = Color(0xFFC62828);
const _kBorder = Color(0xFFE0D8CC);

// ─────────────────────────────────────────────────────────────────────────────
// INVENTORY SCREEN — Màn hình Kho hàng
// ─────────────────────────────────────────────────────────────────────────────
class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen>
    with TickerProviderStateMixin {
  late TabController _tabCtrl;
  final _searchCtrl = TextEditingController();
  late final AnimationController _headerAnimCtrl;
  late final Animation<double> _headerHeightFactor;
  bool _isHeaderCollapsed = false;
  int _tabIndex = 0;
  bool _phieuNhapEnabled = false;
  bool _hideFeatureBanner = false;
  static const _kPrefKey = 'phieu_nhap_enabled';
  static const _kHideBannerKey = 'kho_an_dai_kho_nang_cao';
  static const _kViolet  = Color(0xFF7C3AED);

  String _selectedCategory = 'Tất cả';
  bool _isMultiSelect = false;
  final Set<String> _selectedIds = {};

  bool get _canDeleteItems {
    final session = ref.watch(sessionProvider);
    if (session == null) return false;
    final r = StaffService.canonicalRole(session.role);
    final hasDeletePerm = ref.canDo('kho.delete_item');
    return session.isOwner || r == 'owner' || r == 'manager' || hasDeletePerm;
  }

  bool get _canEditItems {
    final session = ref.watch(sessionProvider);
    if (session == null) return false;
    final r = StaffService.canonicalRole(session.role);
    final hasEditPerm = ref.canDo('kho.edit_item') || ref.canDo('kho.edit_quantity');
    return session.isOwner || r == 'owner' || r == 'manager' || hasEditPerm;
  }

  bool get _canManageBulk {
    final session = ref.watch(sessionProvider);
    if (session == null) return false;
    final r = StaffService.canonicalRole(session.role);
    final hasDeletePerm = ref.canDo('kho.delete_item');
    final hasEditPerm = ref.canDo('kho.edit_item');
    return session.isOwner || r == 'owner' || r == 'manager' || hasDeletePerm || hasEditPerm;
  }

  Future<String> _getStoreId() async {
    final prefs = await SharedPreferences.getInstance();
    final prefId = prefs.getString('auth_store_id');
    if (prefId != null && prefId.isNotEmpty) return prefId;
    final info = await StoreAuthService.getStoreInfo();
    return info['store_id'] ?? '';
  }

  void _toggleSelect(String id) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _selectAll(List<String> ids) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedIds.addAll(ids);
    });
  }

  void _clearSelect() {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedIds.clear();
    });
  }

  String _sanitizeErrorMessage(dynamic error, String fallbackPrefix) {
    final str = error.toString();
    if (str.contains('<!DOCTYPE html>') ||
        str.contains('520') ||
        str.contains('Cloudflare') ||
        str.contains('Bad Gateway') ||
        str.contains('502') ||
        str.contains('504')) {
      return 'Không thể kết nối máy chủ (Máy chủ bận hoặc lỗi mạng). Vui lòng thử lại.';
    }
    return '$fallbackPrefix: $error';
  }

  Future<void> _confirmBatchDelete() async {
    if (!_canDeleteItems) return;
    final count = _selectedIds.length;
    if (count == 0) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: _kRed, size: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Xóa $count món đã chọn?',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            ),
          ],
        ),
        content: const Text(
          'Các món này sẽ được chuyển vào trạng thái đã xoá (Soft Delete). Dữ liệu doanh thu và hoá đơn lịch sử vẫn được bảo toàn.',
          style: TextStyle(fontSize: 14, color: _kInk, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy', style: TextStyle(color: _kMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _kRed,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xác nhận xóa', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        final idsToDelete = _selectedIds.toList();
        await CoreProductRepository.instance.batchSoftDelete(idsToDelete);
        setState(() {
          _selectedIds.clear();
          _isMultiSelect = false;
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('✅ Đã xóa $count món thành công'),
              backgroundColor: _kGreen,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } catch (e, st) {
        AppLogger.error('inventory', 'Lỗi khi xóa hàng loạt $count món', e, st);
        if (mounted) {
          final userMsg = _sanitizeErrorMessage(e, 'Lỗi khi xóa món');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(userMsg),
              backgroundColor: _kRed,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    }
  }

  Future<void> _batchUpdateAvailability(bool isAvailable) async {
    if (!_canManageBulk) return;
    final count = _selectedIds.length;
    if (count == 0) return;
    try {
      final storeId = await _getStoreId();
      if (storeId.isEmpty) throw Exception('Chưa chọn quán');
      final ids = _selectedIds.toList();
      await CoreProductRepository.instance.batchUpdateAvailability(storeId, ids, isAvailable);
      setState(() {
        _selectedIds.clear();
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isAvailable
                ? '✅ Đã bật bán $count món thành công'
                : '⏸️ Đã tắt bán $count món thành công'),
            backgroundColor: isAvailable ? _kGreen : _kOrange,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e, st) {
      AppLogger.error('inventory', 'Lỗi cập nhật trạng thái bán hàng loạt ($count món)', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cập nhật trạng thái thất bại. Hãy chụp lại báo chủ app.'),
            backgroundColor: _kRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _openBatchCategoryDialog(List<String> existingCategories) async {
    if (!_canManageBulk) return;
    final count = _selectedIds.length;
    if (count == 0) return;

    final distinctCats = existingCategories
        .where((c) => c.isNotEmpty && c != 'Tất cả')
        .toSet()
        .toList()
      ..sort();

    String? selectedCat = distinctCats.isNotEmpty ? distinctCats.first : null;
    final customCatCtrl = TextEditingController();
    bool isCustom = false;

    final newCategory = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              const Icon(Icons.drive_file_move_rounded, color: _kViolet, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Đổi danh mục ($count món)',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Chọn danh mục mới cho các món đã chọn:',
                  style: TextStyle(fontSize: 13, color: _kMuted)),
              const SizedBox(height: 12),
              if (distinctCats.isNotEmpty) ...[
                RadioListTile<bool>(
                  title: const Text('Danh mục hiện có', style: TextStyle(fontSize: 14)),
                  value: false,
                  groupValue: isCustom,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: _kNavy,
                  onChanged: (val) => setDlgState(() => isCustom = val ?? false),
                ),
                if (!isCustom)
                  DropdownButtonFormField<String>(
                    value: selectedCat,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    items: distinctCats
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (val) => setDlgState(() => selectedCat = val),
                  ),
                const SizedBox(height: 8),
              ],
              RadioListTile<bool>(
                title: const Text('Nhập danh mục mới', style: TextStyle(fontSize: 14)),
                value: true,
                groupValue: isCustom,
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeColor: _kNavy,
                onChanged: (val) => setDlgState(() => isCustom = val ?? true),
              ),
              if (isCustom)
                TextField(
                  controller: customCatCtrl,
                  decoration: InputDecoration(
                    hintText: 'Ví dụ: Món nhậu đặc biệt...',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Hủy', style: TextStyle(color: _kMuted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kNavy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () {
                final targetCat = isCustom
                    ? customCatCtrl.text.trim()
                    : (selectedCat ?? '').trim();
                if (targetCat.isNotEmpty) {
                  Navigator.pop(ctx, targetCat);
                }
              },
              child: const Text('Cập nhật', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );

    if (newCategory != null && newCategory.isNotEmpty && mounted) {
      try {
        final storeId = await _getStoreId();
        if (storeId.isEmpty) throw Exception('Chưa chọn quán');
        final ids = _selectedIds.toList();
        await CoreProductRepository.instance.batchUpdateCategory(storeId, ids, newCategory);
        setState(() {
          _selectedIds.clear();
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('✅ Đã chuyển $count món sang danh mục "$newCategory"'),
              backgroundColor: _kGreen,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } catch (e, st) {
        AppLogger.error('inventory', 'Lỗi đổi danh mục hàng loạt ($count món)', e, st);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Đổi danh mục thất bại. Hãy chụp lại báo chủ app.'),
              backgroundColor: _kRed,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    }
  }

  Future<void> _confirmSingleDelete(StockItem item) async {
    if (!_canDeleteItems) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: _kRed, size: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Xóa "${item.name}"?',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            ),
          ],
        ),
        content: const Text(
          'Món này sẽ được chuyển vào trạng thái đã xoá (Soft Delete). Dữ liệu doanh thu và hoá đơn lịch sử vẫn được bảo toàn.',
          style: TextStyle(fontSize: 14, color: _kInk, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy', style: TextStyle(color: _kMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _kRed,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xác nhận xóa', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        await ref.read(productRepositoryProvider).softDelete(item.id);
        setState(() {
          _selectedIds.remove(item.id);
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('✅ Đã xóa "${item.name}" thành công'),
              backgroundColor: _kGreen,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } catch (e, st) {
        AppLogger.error('inventory', 'Lỗi khi xóa món: ${item.name} (${item.id})', e, st);
        if (mounted) {
          final userMsg = _sanitizeErrorMessage(e, 'Lỗi khi xóa món');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(userMsg),
              backgroundColor: _kRed,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _headerAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: 1.0,
    );
    _headerHeightFactor = CurvedAnimation(
      parent: _headerAnimCtrl,
      curve: Curves.easeInOutCubic,
    );
    _buildTabCtrl(2); // Hàng hoá & Menu / Cảnh báo
    _loadPref();
  }

  void _collapseHeader() {
    if (_headerAnimCtrl.value > 0 && !_headerAnimCtrl.isAnimating) {
      _headerAnimCtrl.reverse();
      if (!_isHeaderCollapsed) setState(() => _isHeaderCollapsed = true);
    }
  }

  void _expandHeader() {
    if (_headerAnimCtrl.value < 1 && !_headerAnimCtrl.isAnimating) {
      _headerAnimCtrl.forward();
      if (_isHeaderCollapsed) setState(() => _isHeaderCollapsed = false);
    }
  }

  String get _currentTabName {
    if (!_phieuNhapEnabled) {
      return _tabIndex == 0 ? 'Hàng hoá & Menu' : 'Cảnh báo';
    }
    switch (_tabIndex) {
      case 0: return 'Tất cả';
      case 1: return 'Hàng hoá & Menu';
      case 2: return 'Nguyên liệu';
      case 3: return 'Cảnh báo';
      case 4: return 'Phiếu nhập';
      default: return 'Kho hàng';
    }
  }

  void _buildTabCtrl(int length) {
    _tabCtrl = TabController(length: length, vsync: this)
      ..addListener(() {
        if (!_tabCtrl.indexIsChanging) return;
        setState(() {
          _tabIndex = _tabCtrl.index;
          _expandHeader();
        });
      });
  }

  Future<void> _loadPref() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_kPrefKey) ?? false;
    // Đã tắt dải "Quản lý kho nâng cao" thì không hiện lại mỗi lần mở màn.
    if ((prefs.getBool(_kHideBannerKey) ?? false) && !_hideFeatureBanner && mounted) {
      setState(() => _hideFeatureBanner = true);
    }
    if (enabled != _phieuNhapEnabled) {
      setState(() {
        _phieuNhapEnabled = enabled;
        _tabCtrl.dispose();
        _buildTabCtrl(enabled ? 5 : 2);
      });
    }
  }

  Future<void> _togglePhieuNhap(bool val) async {
    HapticFeedback.mediumImpact();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPrefKey, val);
    setState(() {
      _phieuNhapEnabled = val;
      final wasOnLastTab = _tabIndex >= (val ? 4 : 1);
      _tabCtrl.dispose();
      _buildTabCtrl(val ? 5 : 2);
      if (wasOnLastTab && !val) _tabIndex = 0;
    });
  }

  @override
  void dispose() {
    _headerAnimCtrl.dispose();
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final statsAsync = ref.watch(khoStatsProvider);
    final allAsync   = ref.watch(allStockProvider);
    final lowAsync   = ref.watch(lowStockKhoProvider);
    final outAsync   = ref.watch(outOfStockProvider);

    // Tab counts
    final allCount = allAsync.value?.length ?? 0;
    final lowCount = lowAsync.value?.length ?? 0;
    final outCount = outAsync.value?.length ?? 0;
    // Thẻ Cảnh báo chỉ tính món có đặt tồn tối thiểu: món không đặt mà đang âm kho thì nói rõ số món (trước ghi
    // "Tất cả sản phẩm đang đủ hàng 🎉" dù có món âm). Món bán theo công thức: tồn không phải hàng thật.
    final recipeIds = ref.watch(recipeProductIdsProvider).value ?? const <String>{};
    final negUntracked = (allAsync.value ?? const <StockItem>[])
        .where((i) =>
            i.status == StockStatus.untracked && i.stockQty < 0 && !recipeIds.contains(i.id))
        .length;

    final mainBody = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis == Axis.vertical) {
          if (notification is ScrollUpdateNotification) {
            final delta = notification.scrollDelta ?? 0;
            final pixels = notification.metrics.pixels;
            if (pixels <= 10) {
              _expandHeader();
            } else if (delta > 4 && pixels > 40) {
              _collapseHeader();
            } else if (delta < -8) {
              _expandHeader();
            }
          } else if (notification is UserScrollNotification) {
            if (notification.direction == ScrollDirection.reverse &&
                notification.metrics.pixels > 40) {
              _collapseHeader();
            } else if (notification.direction == ScrollDirection.forward) {
              _expandHeader();
            }
          }
        }
        return false;
      },
      child: Column(
        children: [
          // Thanh trạng thái trong suốt: đầu trang thu gọn thì thanh tìm chui dưới đồng hồ/pin →
          // dải navy cao đúng thanh trạng thái, lớn dần theo nhịp thu gọn (mở rộng hết thì cao 0).
          AnimatedBuilder(
            animation: _headerHeightFactor,
            builder: (context, _) => Container(
              color: _kNavy,
              height: MediaQuery.paddingOf(context).top * (1 - _headerHeightFactor.value),
            ),
          ),
          // ── Collapsible Header + Tabs ─────────────────────────────
          ClipRect(
            child: SizeTransition(
              sizeFactor: _headerHeightFactor,
              axisAlignment: -1.0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildHeader(statsAsync),
                  _buildTabBar(allCount, lowCount, outCount),
                ],
              ),
            ),
          ),

          // ── Mini Header Bar on Tab 4 (khi search bar ẩn & header thu gọn)
          if (_isHeaderCollapsed && _phieuNhapEnabled && _tabIndex == 4)
            _buildMiniHeaderTab4(),

          // ── Search bar (ẩn khi tab phiếu nhập) ───────────────────
          // ‼️ FIX: search bar ẩn khi tab Phiếu nhập (index 4 khi enabled, không phải 5)
          // Khi enabled: tabs 0=Tất cả, 1=Hàng hoá, 2=Nguyên liệu, 3=Cảnh báo, 4=Phiếu nhập
          if (!(_phieuNhapEnabled && _tabIndex == 4))
            _buildSearchBar(),

          // ── Content ────────────────────────────────────────────────
          Expanded(
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                // Tab 0 (enabled): Tất cả
                if (_phieuNhapEnabled)
                  _StockList(
                    watchItems: (ref) => ref.watch(allStockProvider),
                    filterQuery: _searchCtrl.text,
                    selectedCategory: _selectedCategory,
                    onSelectCategory: (c) => setState(() => _selectedCategory = c),
                    isMultiSelect: _isMultiSelect,
                    selectedIds: _selectedIds,
                    onToggleSelect: _toggleSelect,
                    onSelectAll: _selectAll,
                    onClearSelect: _clearSelect,
                    canManageBulk: _canManageBulk,
                    canDeleteItems: _canDeleteItems,
                    onBatchDelete: _confirmBatchDelete,
                    onBatchAvailability: _batchUpdateAvailability,
                    onBatchCategory: _openBatchCategoryDialog,
                    onSingleDelete: _confirmSingleDelete,
                    onReceive: _openReceiveSheet,
                    onAdjust: _openAdjustDialog,
                    onHistory: _openHistorySheet,
                    onEdit: _openEditProduct,
                    onTopping: _openToppingSheet,
                    featureCard: _buildFeatureCard(),
                  ),
                // Tab 1 (enabled) / Tab 0 (disabled): Hàng hoá & Menu
                _StockList(
                  watchItems: (ref) => ref.watch(allStockProvider).whenData(
                    (list) => list.where((i) =>
                        !_phieuNhapEnabled ||
                        i.productType == 'purchased' ||
                        i.productType == 'finished').toList()),
                  filterQuery: _searchCtrl.text,
                  selectedCategory: _selectedCategory,
                  onSelectCategory: (c) => setState(() => _selectedCategory = c),
                  isMultiSelect: _isMultiSelect,
                  selectedIds: _selectedIds,
                  onToggleSelect: _toggleSelect,
                  onSelectAll: _selectAll,
                  onClearSelect: _clearSelect,
                  canManageBulk: _canManageBulk,
                  canDeleteItems: _canDeleteItems,
                  onBatchDelete: _confirmBatchDelete,
                  onBatchAvailability: _batchUpdateAvailability,
                  onBatchCategory: _openBatchCategoryDialog,
                  onSingleDelete: _confirmSingleDelete,
                  onReceive: _openReceiveSheet,
                  onAdjust: _openAdjustDialog,
                  onHistory: _openHistorySheet,
                  onEdit: _openEditProduct,
                  onTopping: _openToppingSheet, // ✅ thêm nút Topping
                  onOption: _openOptionSheet, // ✅ thêm nút Tùy chọn (Modifiers)
                  emptyMsg: 'Chưa có hàng hoá/menu nào',
                  emptyIcon: Icons.shopping_bag_rounded,
                  emptyColor: _kMuted,
                  featureCard: _phieuNhapEnabled ? null : _buildFeatureCard(),
                ),

                // Tab 2: Nguyên liệu — chỉ khi bật Phiếu nhập
                if (_phieuNhapEnabled)
                  _StockList(
                    watchItems: (ref) => ref.watch(allStockProvider).whenData(
                      (list) => list.where((i) =>
                          i.productType == 'ingredient' ||
                          i.productType == 'semi_finished').toList()),
                    filterQuery: _searchCtrl.text,
                    selectedCategory: _selectedCategory,
                    onSelectCategory: (c) => setState(() => _selectedCategory = c),
                    isMultiSelect: _isMultiSelect,
                    selectedIds: _selectedIds,
                    onToggleSelect: _toggleSelect,
                    onSelectAll: _selectAll,
                    onClearSelect: _clearSelect,
                    canManageBulk: _canManageBulk,
                    canDeleteItems: _canDeleteItems,
                    onBatchDelete: _confirmBatchDelete,
                    onBatchAvailability: _batchUpdateAvailability,
                    onBatchCategory: _openBatchCategoryDialog,
                    onSingleDelete: _confirmSingleDelete,
                    showCategoryFilter: false,
                    onReceive: _openReceiveSheet,
                    onAdjust: _openAdjustDialog,
                    onHistory: _openHistorySheet,
                    onEdit: _openEditProduct,
                    emptyMsg: 'Chưa có nguyên liệu nào\nThêm SP với danh mục "Nguyên liệu"',
                    emptyIcon: Icons.egg_alt_rounded,
                    emptyColor: _kMuted,
                  ),
                // Tab 3 (enabled) / Tab 2 (disabled): Cảnh báo kho
                _StockList(
                  watchItems: (ref) => ref.watch(allStockProvider).whenData(
                    (list) => list.where((i) =>
                        i.status == StockStatus.low ||
                        i.status == StockStatus.outOfStock).toList()
                      ..sort((a, b) {
                        if (a.status == StockStatus.outOfStock &&
                            b.status != StockStatus.outOfStock) return -1;
                        if (b.status == StockStatus.outOfStock &&
                            a.status != StockStatus.outOfStock) return 1;
                        return a.name.compareTo(b.name);
                      })),
                  filterQuery: _searchCtrl.text,
                  selectedCategory: _selectedCategory,
                  onSelectCategory: (c) => setState(() => _selectedCategory = c),
                  isMultiSelect: _isMultiSelect,
                  selectedIds: _selectedIds,
                  onToggleSelect: _toggleSelect,
                  onSelectAll: _selectAll,
                  onClearSelect: _clearSelect,
                  canManageBulk: _canManageBulk,
                  canDeleteItems: _canDeleteItems,
                  onBatchDelete: _confirmBatchDelete,
                  onBatchAvailability: _batchUpdateAvailability,
                  onBatchCategory: _openBatchCategoryDialog,
                  onSingleDelete: _confirmSingleDelete,
                  showCategoryFilter: false,
                  onReceive: _openReceiveSheet,
                  onAdjust: _openAdjustDialog,
                  onHistory: _openHistorySheet,
                  onEdit: _openEditProduct,
                  onTopping: _openToppingSheet,
                  onOption: _openOptionSheet, // ✅ thêm nút Tùy chọn (Modifiers)
                  emptyMsg: negUntracked > 0
                      ? 'Không có món nào dưới tồn tối thiểu\n'
                          '$negUntracked món không đặt tồn tối thiểu đang âm kho'
                      : 'Không có món nào dưới tồn tối thiểu',
                  emptyIcon: Icons.check_circle_rounded,
                  emptyColor: _kGreen,
                ),
                // Tab 4 (enabled): Phiếu nhập
                if (_phieuNhapEnabled)
                  _PhieuNhapListTab(onCreateNew: _openPhieuNhap),
              ],
            ),
          ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: _kBg,
      body: mainBody,
    );
  }

  Widget _buildTabBar(int allCount, int lowCount, int outCount) {
    return Container(
      color: _kNavy,
      child: TabBar(
        controller: _tabCtrl,
        indicatorColor: _kOrange,
        indicatorWeight: 3,
        labelColor: Colors.white,
        unselectedLabelColor: Colors.white54,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        labelStyle: const TextStyle(
            fontWeight: FontWeight.w700, fontSize: 13),
        labelPadding: const EdgeInsets.symmetric(horizontal: 16),
        tabs: [
          // Tất cả chỉ hiện khi bật Phiếu nhập hàng
          if (_phieuNhapEnabled)
            Tab(text: 'Tất cả ($allCount)'),
          const Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.shopping_bag_rounded, size: 14),
            SizedBox(width: 4),
            Text('Hàng hoá & Menu'),
          ])),
          // Nguyên liệu chỉ hiện khi bật Phiếu nhập hàng
          if (_phieuNhapEnabled)
            const Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.egg_alt_rounded, size: 14),
              SizedBox(width: 4),
              Text('Nguyên liệu'),
            ])),
              // Danh sách Cảnh báo = sắp hết ∪ hết hàng, mà "sắp hết" (tồn ≤ tối thiểu) đã gồm cả
              // hết hàng → đếm lowCount, không cộng outCount (trước đây đếm trùng).
              Tab(
                  child: _TabLabel('Cảnh báo', lowCount,
              color: outCount > 0
                  ? const Color(0xFFC62828)
                  : const Color(0xFFFF6F00))),
          if (_phieuNhapEnabled)
            const Tab(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.receipt_long_rounded, size: 14),
                SizedBox(width: 4),
                Text('Phiếu nhập'),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _buildMiniHeaderTab4() {
    return Container(
      color: _kNavy,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Row(
        children: [
          const Icon(Icons.receipt_long_rounded, color: Colors.white, size: 16),
          const SizedBox(width: 6),
          const Text(
            'Phiếu nhập hàng',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const Spacer(),
          InkWell(
            onTap: _expandHeader,
            borderRadius: BorderRadius.circular(8),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  Text('Hiện thanh Tab', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  SizedBox(width: 4),
                  Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 18),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Feature Toggle Card ─────────────────────────────────────────────────────
  Widget? _buildFeatureCard() => _hideFeatureBanner
      ? null
      : _FeatureToggleCard(
          enabled: _phieuNhapEnabled,
          onToggle: _togglePhieuNhap,
          onDismiss: () {
            setState(() => _hideFeatureBanner = true);
            SharedPreferences.getInstance()
                .then((p) => p.setBool(_kHideBannerKey, true));
          },
        );

  // ─────────────────────────────────────────────────────────────────────────
  // HEADER — Thống kê + title
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildHeader(AsyncValue<KhoStats> statsAsync) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [_kNavy, _kNavyL],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Title row
              Row(
                children: [
                  // Co lại thay vì đẩy 5 nút tràn khi chữ máy để cỡ lớn trên màn 360dp.
                  const Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text('Kho hàng',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20, fontWeight: FontWeight.w900,
                          letterSpacing: -0.5,
                        )),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.history_rounded,
                        color: Colors.white, size: 22),
                    onPressed: _openRecentMovements,
                    tooltip: 'Biến động kho gần đây',
                  ),
                  IconButton(
                    icon: const Icon(Icons.sticky_note_2_outlined,
                        color: Colors.white, size: 22),
                    onPressed: () => showQuickNoteManager(context),
                    tooltip: 'Ghi chú nhanh',
                  ),
                  IconButton(
                    icon: Icon(
                      _phieuNhapEnabled ? Icons.receipt_long_rounded : Icons.receipt_long_outlined,
                      color: _phieuNhapEnabled ? _kOrange : Colors.white70,
                      size: 22,
                    ),
                    onPressed: () => _togglePhieuNhap(!_phieuNhapEnabled),
                    tooltip: _phieuNhapEnabled ? 'Tắt phiếu nhập nâng cao' : 'Bật phiếu nhập nâng cao',
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_circle_rounded,
                        color: Colors.white, size: 26),
                    onPressed: _openAddProduct,
                    tooltip: 'Thêm sản phẩm',
                  ),
                  IconButton(
                    icon: const Icon(Icons.keyboard_arrow_up_rounded,
                        color: Colors.white70, size: 24),
                    onPressed: _collapseHeader,
                    tooltip: 'Thu gọn thanh Tab & Thống kê',
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Stat cards
              statsAsync.when(
                loading: () => const SizedBox(height: 38,
                  child: Center(child: CircularProgressIndicator(
                    color: Colors.white, strokeWidth: 2))),
                error: (_, __) => const SizedBox.shrink(),
                data: (stats) {
                  // Màn < 600dp: bỏ icon, ô "Giá trị kho" rộng gấp đôi → 4 ô vẫn 1 hàng, không cắt chữ.
                  final compact = MediaQuery.sizeOf(context).width < 600;
                  return Row(
                    spacing: compact ? 6 : 8,
                    children: [
                      _HeaderStat(
                        value: '${stats.totalItems}',
                        label: 'Sản phẩm',
                        icon: Icons.category_rounded,
                        compact: compact,
                      ),
                      _HeaderStat(
                        value: '${stats.lowStockItems}',
                        label: 'Sắp hết',
                        icon: Icons.warning_amber_rounded,
                        highlight: stats.lowStockItems > 0,
                        compact: compact,
                      ),
                      _HeaderStat(
                        value: '${stats.outOfStockItems}',
                        label: 'Hết hàng',
                        icon: Icons.remove_shopping_cart_rounded,
                        highlight: stats.outOfStockItems > 0,
                        highlightColor: _kRed,
                        compact: compact,
                      ),
                      _HeaderStat(
                        value: _fmtShort(stats.totalValue),
                        label: 'Giá trị kho',
                        icon: Icons.account_balance_wallet_rounded,
                        compact: compact,
                        flex: compact ? 2 : 1,
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(
        children: [
          if (_isHeaderCollapsed) ...[
            Tooltip(
              message: 'Mở rộng thanh Tab & Thống kê',
              child: Material(
                color: _kNavy.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _expandHeader,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.tab_unselected_rounded, size: 16, color: _kNavy),
                        // Màn < 600dp: bỏ tên tab — "Hàng hoá & Menu" bóp ô tìm chỉ còn icon.
                        if (MediaQuery.sizeOf(context).width >= 600) ...[
                          const SizedBox(width: 5),
                          Text(
                            _currentTabName,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _kNavy,
                            ),
                          ),
                        ],
                        const SizedBox(width: 3),
                        const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: _kNavy),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Tìm sản phẩm, SKU...',
                hintStyle: const TextStyle(color: _kMuted, fontSize: 14),
                prefixIcon: const Icon(Icons.search_rounded,
                    color: _kMuted, size: 20),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        tooltip: 'Xoá chữ tìm',
                        icon: const Icon(Icons.close_rounded,
                            color: _kMuted, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {});
                        },
                      )
                    : null,
                filled: true,
                fillColor: _kBg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: _kBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: _kBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: _kNavy, width: 2),
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
          ),
          // Người được bật/tắt bán, đổi danh mục hàng loạt cũng cần nút này (màn hẹp không có ô tích).
          if (_canManageBulk) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: _isMultiSelect ? 'Hủy chế độ chọn nhiều' : 'Chọn nhiều món',
              child: Material(
                color: _isMultiSelect ? _kRed : _kNavy.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _isMultiSelect = !_isMultiSelect;
                      if (!_isMultiSelect) _selectedIds.clear();
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    child: Row(
                      children: [
                        Icon(
                          _isMultiSelect ? Icons.close_rounded : Icons.checklist_rounded,
                          size: 18,
                          color: _isMultiSelect ? Colors.white : _kNavy,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _isMultiSelect ? 'Hủy' : 'Chọn',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: _isMultiSelect ? Colors.white : _kNavy,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ACTIONS
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _openReceiveSheet(StockItem item) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ReceiveStockSheet(product: item),
    );
  }

  void _openAdjustDialog(StockItem item) {
    showDialog(
      context: context,
      builder: (ctx) => _AdjustDialog(item: item),
    );
  }

  void _openHistorySheet(StockItem item) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _HistorySheet(item: item),
    );
  }

  void _openRecentMovements() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _RecentMovementsSheet(),
    );
  }

  void _openPhieuNhap() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const PhieuNhapHangScreen(),
        fullscreenDialog: true,
      ),
    );
  }

  void _openAddProduct() {
    final allItems = ref.read(allStockProvider).value ?? [];
    final storeCustomCats = allItems
        .map((i) => (i.category ?? '').trim())
        .where((c) => c.isNotEmpty && !const ['Đồ ăn', 'Đồ uống', 'Tráng miệng', 'Combo', 'Nguyên liệu', 'Bán thành phẩm', 'Topping', 'Khác'].contains(c))
        .toSet()
        .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _EditProductSheet(
        product: null,
        initialCustomCategories: storeCustomCats,
        onSaved: (name, price, cost, cat, unit, minStock, {String? imageUrl, bool isTopping = false, String toppingUnit = 'phần', String stationCode = 'bep_nong', double conversionRate = 0, String conversionUnit = '', double parStock = 0, int? shelfLifeHours}) async {
          final productType = cat == 'Nguyên liệu'
              ? 'ingredient'
              : cat == 'Bán thành phẩm'
                  ? 'semi_finished'
                  : 'finished';
          try {
            await ref.read(productRepositoryProvider).create(
              name: name, sellPrice: price, costPrice: cost,
              category: cat.isEmpty ? null : cat,
              unit: unit.isEmpty ? 'phần' : unit,
              productType: productType,
              minStock: minStock,
              parStock: parStock,
              shelfLifeHours: shelfLifeHours,
              isAvailable: true,
              imageUrl: imageUrl,
              isTopping: isTopping,
              toppingUnit: isTopping ? toppingUnit : null,
              stationCode: stationCode,
              conversionRate: conversionRate,
              conversionUnit: conversionUnit,
            );
            if (ctx.mounted) {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                content: Text('✅ Đã thêm "$name"${isTopping ? ' (Topping)' : ''}'),
                behavior: SnackBarBehavior.floating));
            }
          } catch (e, st) {
            AppLogger.error('inventory', 'Lỗi khi tạo món: $name', e, st);
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                content: Text('Tạo món thất bại. Hãy chụp lại báo chủ app.'),
                backgroundColor: _kRed,
                behavior: SnackBarBehavior.floating));
            }
          }
        },
      ),
    );
  }

  void _openToppingSheet(StockItem item) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ToppingLinkSheet(product: item),
    );
  }

  void _openOptionSheet(StockItem item) {
    // Chuyển đổi StockItem sang ProductModel tạm thời vì _ModifierManagerSheet dùng ProductModel
    final productModel = ProductModel(
      id: item.id,
      storeId: '', // Sẽ được tự load bên trong sheet qua StoreAuthService
      name: item.name,
      sku: item.sku,
      category: item.category,
      unit: item.unit,
      productType: item.productType,
      stockQty: item.stockQty,
      minStock: item.minStock,
      sellPrice: item.sellPrice,
      costPrice: item.costPrice,
      imageUrl: item.imageUrl,
      stationCode: item.stationCode,
      isAvailable: true,
      isActive: true,
      isDeleted: false,
      isTopping: item.isTopping,
      toppingUnit: item.toppingUnit,
    );
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ModifierManagerSheet(product: productModel),
    );
  }

  void _openEditProduct(StockItem item) {
    final allItems = ref.read(allStockProvider).value ?? [];
    final storeCustomCats = allItems
        .map((i) => (i.category ?? '').trim())
        .where((c) => c.isNotEmpty && !const ['Đồ ăn', 'Đồ uống', 'Tráng miệng', 'Combo', 'Nguyên liệu', 'Bán thành phẩm', 'Topping', 'Khác'].contains(c))
        .toSet()
        .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _EditProductSheet(
        product: item,
        initialCustomCategories: storeCustomCats,
        onSaved: (name, price, cost, cat, unit, minStock, {String? imageUrl, bool isTopping = false, String toppingUnit = 'phần', String stationCode = 'bep_nong', double conversionRate = 0, String conversionUnit = '', double parStock = 0, int? shelfLifeHours}) async {
          final productType = cat == 'Nguyên liệu'
              ? 'ingredient'
              : cat == 'Bán thành phẩm'
                  ? 'semi_finished'
                  : 'finished';
          final sellPriceInt = price.isNaN || price.isInfinite ? 0 : price.truncate();
          final costPriceInt  = cost.isNaN  || cost.isInfinite  ? 0 : cost.truncate();
          final minStockInt   = minStock.isNaN ? 0 : minStock.truncate();
          final updateMap = {
            'name': name,
            'sell_price': sellPriceInt,
            'cost_price': costPriceInt,
            'category': cat.isEmpty ? null : cat,
            'unit': unit.isEmpty ? 'phần' : unit,
            'min_stock': minStockInt,
            'par_stock': parStock.isNaN ? 0 : parStock,
            'shelf_life_hours': (shelfLifeHours != null && shelfLifeHours > 0) ? shelfLifeHours : null,
            'product_type': productType,
            'is_topping': isTopping,
            'topping_unit': isTopping ? toppingUnit : null,
            'station_code': stationCode,
            'conversion_rate': conversionRate,
            'conversion_unit': conversionUnit,
            if (imageUrl != null) 'image_url': imageUrl,
          };
          try {
            await ref.read(productRepositoryProvider).update(item.id, updateMap);
            if (ctx.mounted) {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                content: Text('✅ Cập nhật "$name" thành công'),
                behavior: SnackBarBehavior.floating));
            }
          } catch (e, st) {
            AppLogger.error('inventory', 'Lỗi khi cập nhật món: $name (${item.id})', e, st);
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                content: Text('Cập nhật món thất bại. Hãy chụp lại báo chủ app.'),
                backgroundColor: _kRed,
                behavior: SnackBarBehavior.floating));
            }
          }
        },
        onDelete: _canDeleteItems ? () async {
          try {
            await ref.read(productRepositoryProvider).softDelete(item.id);
            if (ctx.mounted) {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                content: Text('Ẩn "${item.name}" thành công'),
                behavior: SnackBarBehavior.floating));
            }
          } catch (e, st) {
            AppLogger.error('inventory', 'Lỗi khi xóa món: ${item.name} (${item.id})', e, st);
            if (ctx.mounted) {
              final userMsg = _sanitizeErrorMessage(e, 'Lỗi khi xóa món');
              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                content: Text(userMsg),
                backgroundColor: _kRed,
                behavior: SnackBarBehavior.floating));
            }
          }
        } : null,
      ),
    );
  }

  String _fmtShort(double v) => fmtMoney(v);
}

// ─────────────────────────────────────────────────────────────────────────────
// STOCK LIST — Generic list widget tái sử dụng cho 3 tab
// ─────────────────────────────────────────────────────────────────────────────
class _StockList extends ConsumerStatefulWidget {
  final AsyncValue<List<StockItem>> Function(WidgetRef ref) watchItems;
  final String filterQuery;
  final String selectedCategory;
  final void Function(String) onSelectCategory;
  final bool isMultiSelect;
  final Set<String> selectedIds;
  final void Function(String) onToggleSelect;
  final void Function(List<String>) onSelectAll;
  final VoidCallback onClearSelect;
  final bool canManageBulk;
  final bool canDeleteItems;
  final VoidCallback onBatchDelete;
  final void Function(bool) onBatchAvailability;
  final void Function(List<String>) onBatchCategory;
  final void Function(StockItem) onSingleDelete;
  final void Function(StockItem) onReceive;
  final void Function(StockItem) onAdjust;
  final void Function(StockItem) onHistory;
  final void Function(StockItem) onEdit;
  final void Function(StockItem)? onTopping; // Sheet cấu hình topping riêng
  final void Function(StockItem)? onOption;  // Sheet cấu hình modifier/tùy chọn riêng
  final String emptyMsg;
  final IconData emptyIcon;
  final Color emptyColor;
  final Widget? featureCard;  // Optional Feature Toggle Card
  final bool showCategoryFilter;

  const _StockList({
    required this.watchItems,
    required this.filterQuery,
    this.selectedCategory = 'Tất cả',
    this.onSelectCategory = _defaultSelectCat,
    this.isMultiSelect = false,
    this.selectedIds = const {},
    this.onToggleSelect = _defaultToggle,
    this.onSelectAll = _defaultSelectAll,
    this.onClearSelect = _defaultClear,
    this.canManageBulk = false,
    this.canDeleteItems = false,
    this.onBatchDelete = _defaultVoid,
    this.onBatchAvailability = _defaultBool,
    this.onBatchCategory = _defaultListStr,
    this.onSingleDelete = _defaultStockItem,
    required this.onReceive,
    required this.onAdjust,
    required this.onHistory,
    required this.onEdit,
    this.onTopping,
    this.onOption,
    this.emptyMsg = 'Không có sản phẩm nào',
    this.emptyIcon = Icons.inventory_2_rounded,
    this.emptyColor = _kMuted,
    this.featureCard,
    this.showCategoryFilter = true,
  });

  static void _defaultSelectCat(String _) {}
  static void _defaultToggle(String _) {}
  static void _defaultSelectAll(List<String> _) {}
  static void _defaultClear() {}
  static void _defaultVoid() {}
  static void _defaultBool(bool _) {}
  static void _defaultListStr(List<String> _) {}
  static void _defaultStockItem(StockItem _) {}

  @override
  ConsumerState<_StockList> createState() => _StockListState();
}

class _StockListState extends ConsumerState<_StockList> {
  late final ScrollController _verticalScrollCtrl;
  bool _showScrollToTop = false;

  @override
  void initState() {
    super.initState();
    _verticalScrollCtrl = ScrollController();
    _verticalScrollCtrl.addListener(_onScroll);
  }

  void _onScroll() {
    final show = _verticalScrollCtrl.hasClients && _verticalScrollCtrl.offset > 180;
    if (show != _showScrollToTop) {
      setState(() => _showScrollToTop = show);
    }
  }

  @override
  void dispose() {
    _verticalScrollCtrl.removeListener(_onScroll);
    _verticalScrollCtrl.dispose();
    super.dispose();
  }

  /// Món có công thức — đọc trong build, dùng ở itemBuilder (chạy lúc dàn trang, không gọi ref.watch được).
  Set<String> _recipeIds = const {};

  @override
  Widget build(BuildContext context) {
    _recipeIds = ref.watch(recipeProductIdsProvider).value ?? const {};
    final async = widget.watchItems(ref);

    return async.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: _kNavy)),
      error: (e, st) {
        AppLogger.error('inventory', 'Tải danh mục/món thất bại: $e', e, st);
        return const Center(child: Text('Tải dữ liệu thất bại. Hãy chụp lại báo chủ app.'));
      },
      data: (items) {
        final selectedIds = widget.selectedIds;
        final canManageBulk = widget.canManageBulk;
        // 1. Trích xuất danh sách danh mục
        final categories = [
          'Tất cả',
          ...items
              .map((i) => i.category ?? 'Khác')
              .where((c) => c.isNotEmpty)
              .toSet()
              .toList()
            ..sort(),
        ];

        // 2. Lọc theo search + category
        final filtered = items.where((i) {
          final matchQuery = widget.filterQuery.isEmpty ||
              // Tìm không dấu như Bán hàng ("thom" ra "Nước ép Thơm", "tsbdp" ra "Trà Sữa Bơ Đậu Phộng").
              i.name.containsSearch(widget.filterQuery) ||
              (i.sku?.containsSearch(widget.filterQuery) ?? false);
          final matchCategory = widget.selectedCategory == 'Tất cả' ||
              (i.category ?? 'Khác') == widget.selectedCategory;
          return matchQuery && matchCategory;
        }).toList();

        final allFilteredIds = filtered.map((i) => i.id).toList();
        final isAllSelected = filtered.isNotEmpty &&
            allFilteredIds.every((id) => widget.selectedIds.contains(id));

        return Column(
          children: [
            // Thanh chip Danh Mục (nếu có từ 2 danh mục trở lên)
            if (widget.showCategoryFilter && categories.length > 2)
              Container(
                height: 42,
                color: Colors.white,
                padding: const EdgeInsets.only(bottom: 6),
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: categories.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final cat = categories[idx];
                    final isCatActive = cat == widget.selectedCategory;
                    final count = cat == 'Tất cả'
                        ? items.length
                        : items.where((i) => (i.category ?? 'Khác') == cat).length;
                    return GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        widget.onSelectCategory(cat);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          color: isCatActive ? _kNavy : _kBg,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isCatActive ? _kNavy : _kBorder,
                            width: 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              cat,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: isCatActive ? FontWeight.w700 : FontWeight.w500,
                                color: isCatActive ? Colors.white : _kInk,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: isCatActive
                                    ? Colors.white.withValues(alpha: 0.2)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '$count',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isCatActive ? Colors.white : _kMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

            // Feature Toggle Card (nếu có) — thẻ tự có lề 12/4, không bọc thêm lề.
            if (widget.featureCard != null) widget.featureCard!,

            // ── Sticky Top Bar (Thanh Tác Vụ Ghim Đầu Bảng) ────────
            if (selectedIds.isNotEmpty && canManageBulk)
              _buildStickyTopBar(context, categories),

            // ── Danh sách thẻ (< 660dp) / Dense Data Table (≥ 660dp) ──
            // Đo bề rộng thật của vùng danh sách (máy tính bảng còn thanh bên 89dp). Dưới 660dp bảng
            // cắt "Không theo dõi" và giá từ 10 triệu thành "…" nên vẫn dùng thẻ.
            Expanded(
              child: filtered.isEmpty
                  ? _buildEmpty(
                      // Có hàng mà tìm không ra: nói đúng là không tìm thấy, không phải "chưa có hàng".
                      items.isNotEmpty && widget.filterQuery.trim().isNotEmpty
                          ? 'Không tìm thấy món khớp "${widget.filterQuery.trim()}"'
                          : widget.emptyMsg,
                      widget.emptyIcon,
                      widget.emptyColor)
                  : LayoutBuilder(
                      builder: (context, constraints) => constraints.maxWidth < 660
                          ? _buildCardList(filtered, isAllSelected, allFilteredIds, items.length)
                          : _buildDenseDataTable(
                              context, filtered, isAllSelected, allFilteredIds, items.length),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildStickyTopBar(BuildContext context, List<String> categories) {
    final count = widget.selectedIds.length;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: _kNavy,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // "Hủy chọn" button with label/badge: "Đã chọn: ${_selectedIds.length} món" -> clears _selectedIds
            Material(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: widget.onClearSelect,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.close_rounded, size: 16, color: Colors.white),
                      const SizedBox(width: 4),
                      Text(
                        'Đã chọn: $count món',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),

            // "Bật bán" button
            ElevatedButton.icon(
              onPressed: () => widget.onBatchAvailability(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2E7D32),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              icon: const Icon(Icons.check_circle_outline_rounded, size: 15),
              label: const Text('Bật bán',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 8),

            // "Tắt bán" button
            ElevatedButton.icon(
              onPressed: () => widget.onBatchAvailability(false),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFE65100),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              icon: const Icon(Icons.pause_circle_outline_rounded, size: 15),
              label: const Text('Tắt bán',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 8),

            // "Đổi danh mục" button
            ElevatedButton.icon(
              onPressed: () => widget.onBatchCategory(categories),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF5B21B6),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              icon: const Icon(Icons.drive_file_move_outlined, size: 15),
              label: const Text('Đổi danh mục',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),

            if (widget.canDeleteItems) ...[
              const SizedBox(width: 8),
              // "Xóa (X) món" button in red (_kRed)
              ElevatedButton.icon(
                onPressed: widget.onBatchDelete,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kRed,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.delete_sweep_rounded, size: 15),
                label: Text('Xóa ($count) món',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTableHeader(bool isAllSelected, List<String> allFilteredIds) {
    return Container(
      height: 42,
      decoration: const BoxDecoration(
        color: Color(0xFFF1F5F9),
        border: Border(
          top: BorderSide(color: _kBorder, width: 0.8),
          bottom: BorderSide(color: _kBorder, width: 1.0),
        ),
      ),
      child: Row(
        children: [
          // Column 1: [Checkbox] (44px) - Master "Chọn tất cả" checkbox
          SizedBox(
            width: 44,
            child: Center(
              child: widget.canManageBulk
                  ? InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        if (isAllSelected) {
                          widget.onClearSelect();
                        } else {
                          widget.onSelectAll(allFilteredIds);
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(4.0),
                        child: Checkbox(
                          value: isAllSelected,
                          tristate: widget.selectedIds.isNotEmpty && !isAllSelected,
                          onChanged: (val) {
                            HapticFeedback.selectionClick();
                            if (isAllSelected) {
                              widget.onClearSelect();
                            } else {
                              widget.onSelectAll(allFilteredIds);
                            }
                          },
                          activeColor: _kNavy,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                          ),
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),

          // Column 2: [Ảnh/Icon] (48px)
          const SizedBox(
            width: 48,
            child: Center(
              child: Text(
                'Ảnh',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: _kMuted,
                ),
              ),
            ),
          ),

          // Column 3: [Tên món & SKU] (flex 3)
          const Expanded(
            flex: 3,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Text('Tên món & SKU', style: _kHeadStyle),
            ),
          ),

          // Column 4-7: [Danh mục] [Tồn kho & Min stock] [Giá bán] [Trạng thái kinh doanh] (flex 2)
          _flexCell(const Text('Danh mục', style: _kHeadStyle)),
          _flexCell(const Text('Tồn kho & Min', style: _kHeadStyle)),
          _flexCell(const Text('Giá bán', style: _kHeadStyle)),
          _flexCell(const Text('Trạng thái', style: _kHeadStyle)),

          // Column 8: [Thao tác ⋮] (46px)
          const SizedBox(
            width: 46,
            child: Center(
              child: Icon(Icons.more_horiz_rounded, size: 18, color: _kMuted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDenseDataTable(
    BuildContext context,
    List<StockItem> filtered,
    bool isAllSelected,
    List<String> allFilteredIds,
    int totalItemsCount,
  ) {
    // Chỉ dựng khi rộng ≥ 600dp và cột co giãn theo tỉ lệ → không còn cố định 820dp phải vuốt ngang.
    return Column(
      children: [
        _buildTableHeader(isAllSelected, allFilteredIds),
        Expanded(
          child: Scrollbar(
            controller: _verticalScrollCtrl,
            thumbVisibility: true,
            trackVisibility: true,
            interactive: true,
            thickness: 8.0,
            radius: const Radius.circular(4),
            child: ListView.builder(
              controller: _verticalScrollCtrl,
              // Ghi rõ 0: bỏ trống thì ListView tự cộng lề thanh trạng thái → 1 hàng trống dưới tiêu đề.
              padding: EdgeInsets.zero,
              physics: const AlwaysScrollableScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              itemExtent: 50.0,
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final item = filtered[index];
                final isSelected = widget.selectedIds.contains(item.id);
                final isSelectMode = widget.isMultiSelect || widget.selectedIds.isNotEmpty;
                return _InventoryTableRow(
                  item: item,
                  byRecipe: _recipeIds.contains(item.id),
                  isSelected: isSelected,
                  isMultiSelect: isSelectMode,
                  canManageBulk: widget.canManageBulk,
                  onToggleSelect: () => widget.onToggleSelect(item.id),
                  onRowTap: isSelectMode
                      ? () => widget.onToggleSelect(item.id)
                      : () => widget.onEdit(item),
                  menu: _buildItemMenu(item),
                );
              },
            ),
          ),
        ),
        // Footer status bar
        Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: const BoxDecoration(
            color: Color(0xFFF9FAFB),
            border: Border(
              top: BorderSide(color: Color(0xFFE5E7EB), width: 1.0),
            ),
          ),
          child: Row(
            children: [
              Text(
                'Hiển thị ${filtered.length} / $totalItemsCount món',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _kMuted,
                ),
              ),
              const Spacer(),
              if (_showScrollToTop)
                InkWell(
                  onTap: _scrollToTop,
                  borderRadius: BorderRadius.circular(6),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.arrow_upward_rounded, size: 14, color: _kNavy),
                        SizedBox(width: 4),
                        Text(
                          'Lên đầu trang',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: _kNavy,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  void _scrollToTop() => _verticalScrollCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );

  /// Màn < 600dp (máy POS Sunmi V3 360dp): thẻ gọn thay bảng 8 cột — thấy ngay tên, tồn, giá.
  Widget _buildCardList(
    List<StockItem> filtered,
    bool isAllSelected,
    List<String> allFilteredIds,
    int totalItemsCount,
  ) {
    final isSelectMode = widget.isMultiSelect || widget.selectedIds.isNotEmpty;
    final showCheckbox = isSelectMode && widget.canManageBulk;
    final head = showCheckbox ? 1 : 0; // dòng "Chọn tất cả" (thay ô tích ở tiêu đề bảng)
    return Stack(
      children: [
        ListView.builder(
          controller: _verticalScrollCtrl,
          // Đáy chừa 56dp: nút voi Boom nhô lên giữa thanh dưới (main.dart, centerDocked) không che món cuối.
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 56),
          itemCount: head + filtered.length + 1,
          itemBuilder: (context, i) {
            if (i < head) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => isAllSelected
                        ? widget.onClearSelect()
                        : widget.onSelectAll(allFilteredIds),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Icon(
                            isAllSelected
                                ? Icons.check_box_rounded
                                : Icons.check_box_outline_blank_rounded,
                            size: 22,
                            color: isAllSelected ? _kNavy : _kMuted,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Chọn tất cả (${filtered.length} món)',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: _kNavy,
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
            final index = i - head;
            if (index == filtered.length) {
              return Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Hiển thị ${filtered.length} / $totalItemsCount món',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _kMuted,
                  ),
                ),
              );
            }
            final item = filtered[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _StockCard(
                item: item,
                byRecipe: _recipeIds.contains(item.id),
                isSelected: widget.selectedIds.contains(item.id),
                showCheckbox: showCheckbox,
                onTap: isSelectMode
                    ? () => widget.onToggleSelect(item.id)
                    : () => widget.onEdit(item),
                // Thẻ không hiện ô tích sẵn như bảng → nhấn giữ để bắt đầu chọn nhiều.
                onLongPress: widget.canManageBulk
                    ? () => widget.onToggleSelect(item.id)
                    : null,
                menu: _buildItemMenu(item),
              ),
            );
          },
        ),
        if (_showScrollToTop)
          Positioned(
            right: 12,
            bottom: 12,
            child: Material(
              color: _kNavy,
              shape: const CircleBorder(),
              elevation: 3,
              child: IconButton(
                onPressed: _scrollToTop,
                tooltip: 'Lên đầu trang',
                icon: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 20),
              ),
            ),
          ),
      ],
    );
  }

  /// Nút ⋮ thao tác 1 món — dùng chung cho hàng bảng và thẻ.
  Widget _buildItemMenu(StockItem item) {
    final canDeleteItems = widget.canDeleteItems;
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded, size: 20, color: _kInk),
      padding: EdgeInsets.zero,
      tooltip: 'Thao tác',
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      onSelected: (action) {
        switch (action) {
          case 'edit':
            widget.onEdit(item);
            break;
          case 'receive':
            widget.onReceive(item);
            break;
          case 'adjust':
            widget.onAdjust(item);
            break;
          case 'history':
            widget.onHistory(item);
            break;
          case 'topping':
            widget.onTopping?.call(item);
            break;
          case 'option':
            widget.onOption?.call(item);
            break;
          case 'delete':
            widget.onSingleDelete(item);
            break;
        }
      },
      itemBuilder: (ctx) => [
        const PopupMenuItem(
          value: 'edit',
          child: _PopupMenuItemRow(
            icon: Icons.edit_outlined,
            label: 'Sửa thông tin món',
            color: _kNavy,
          ),
        ),
        const PopupMenuItem(
          value: 'receive',
          child: _PopupMenuItemRow(
            icon: Icons.add_circle_outline_rounded,
            label: 'Nhập kho',
            color: _kGreen,
          ),
        ),
        const PopupMenuItem(
          value: 'adjust',
          child: _PopupMenuItemRow(
            icon: Icons.tune_rounded,
            label: 'Điều chỉnh tồn kho',
            color: _kOrange,
          ),
        ),
        const PopupMenuItem(
          value: 'history',
          child: _PopupMenuItemRow(
            icon: Icons.history_rounded,
            label: 'Lịch sử xuất nhập',
            color: _kMuted,
          ),
        ),
        if (widget.onTopping != null && !item.isTopping)
          const PopupMenuItem(
            value: 'topping',
            child: _PopupMenuItemRow(
              icon: Icons.bubble_chart_outlined,
              label: 'Cấu hình Topping',
              color: Color(0xFFE85D20),
            ),
          ),
        if (widget.onOption != null && !item.isTopping)
          const PopupMenuItem(
            value: 'option',
            child: _PopupMenuItemRow(
              icon: Icons.tune_rounded,
              label: 'Tùy chọn món (Modifiers)',
              color: Color(0xFF7C3AED),
            ),
          ),
        if (canDeleteItems) ...[
          const PopupMenuDivider(height: 8),
          const PopupMenuItem(
            value: 'delete',
            child: _PopupMenuItemRow(
              icon: Icons.delete_outline_rounded,
              label: 'Xóa món',
              color: _kRed,
            ),
          ),
        ],
      ],
    );
  }


  Widget _buildEmpty(String msg, IconData icon, Color color) {

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 64, color: color.withValues(alpha: 0.4)),
          const SizedBox(height: 16),
          Text(msg,
            style: TextStyle(
              fontSize: 15, fontWeight: FontWeight.w600,
              color: color.withValues(alpha: 0.7)),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// DENSE DATA TABLE ROW — 1 dòng món trong bảng dữ liệu
// ─────────────────────────────────────────────────────────────────────────────
class _InventoryTableRow extends StatelessWidget {
  final StockItem item;
  final bool byRecipe; // món có công thức: bán chỉ trừ nguyên liệu, số tồn của món không dùng
  final bool isSelected;
  final bool isMultiSelect;
  final bool canManageBulk;
  final VoidCallback onToggleSelect;
  final VoidCallback onRowTap;
  final Widget menu; // nút ⋮ (_StockListState._buildItemMenu)

  const _InventoryTableRow({
    required this.item,
    this.byRecipe = false,
    required this.isSelected,
    this.isMultiSelect = false,
    required this.canManageBulk,
    required this.onToggleSelect,
    required this.onRowTap,
    required this.menu,
  });

  @override
  Widget build(BuildContext context) {
    final isSelling = item.isAvailable && item.isActive;
    return Material(
      color: isSelected ? const Color(0xFFEFF6FF) : Colors.white,
      child: InkWell(
        onTap: onRowTap,
        hoverColor: const Color(0xFFF8FAFC),
        child: Container(
          height: 50.0,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: isSelected ? _kNavy.withValues(alpha: 0.25) : _kBorder.withValues(alpha: 0.6),
                width: 0.7,
              ),
            ),
          ),
          child: Row(
            children: [
              // Column 1: [Checkbox] (44px)
              SizedBox(
                width: 44,
                child: Center(
                  child: canManageBulk
                      ? InkWell(
                          borderRadius: BorderRadius.circular(4),
                          onTap: onToggleSelect,
                          child: Padding(
                            padding: const EdgeInsets.all(4.0),
                            child: Checkbox(
                              value: isSelected,
                              onChanged: (_) {
                                HapticFeedback.selectionClick();
                                onToggleSelect();
                              },
                              activeColor: _kNavy,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(4),
                              ),
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),

              // Column 2: [Ảnh/Icon] (48px) - 32x32 thumbnail
              SizedBox(
                width: 48,
                child: Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      width: 32,
                      height: 32,
                      color: _kBg,
                      child: item.imageUrl != null && item.imageUrl!.isNotEmpty
                          ? Image.network(
                              item.imageUrl!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  _catIcon(item.category, 18),
                            )
                          : _catIcon(item.category, 18),
                    ),
                  ),
                ),
              ),

              // Column 3: [Tên món & SKU] (flex 3 — cùng tỉ lệ với tiêu đề)
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        // Không có SKU thì tên được 2 dòng (hàng cao 50dp đủ chỗ) thay vì "…".
                        maxLines: (item.sku?.isNotEmpty ?? false) ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _kInk,
                          height: 1.2,
                        ),
                      ),
                      if (item.sku != null && item.sku!.isNotEmpty)
                        Text(
                          item.sku!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: _kMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // Column 4: [Danh mục] (flex 2) — tên dài xuống 2 dòng (hàng cao 50) thay vì "…"
              _flexCell(Align(
                alignment: Alignment.centerLeft,
                child: _CategoryChip(item.category, maxLines: 2),
              )),

              // Column 5: [Tồn kho & Min stock] (flex 2)
              _flexCell(
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      byRecipe ? 'Theo công thức' : item.stockLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: byRecipe || item.status == StockStatus.untracked
                            ? _kMuted
                            : item.stockQty <= 0
                            ? _kRed
                            : (item.stockQty <= item.minStock ? _kOrange : _kGreen),
                      ),
                    ),
                    if (!byRecipe)
                      Text(
                        'min ${item.minStock % 1 == 0 ? item.minStock.toInt() : item.minStock}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: _kMuted,
                        ),
                      ),
                  ],
                ),
              ),

              // Column 6: [Giá bán] (flex 2) — đủ số "25.000 đ"
              _flexCell(Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  fmtVnd(item.sellPrice),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: _kInk,
                  ),
                ),
              )),

              // Column 7: [Trạng thái kinh doanh] (flex 2) — không lề phải (cột ⋮ kế bên đã trống);
              // cột hẹp thì thu nhỏ nhãn, không xuống dòng
              _flexCell(
                Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _SellingBadge(isSelling),
                  ),
                ),
                gap: 0,
              ),

              // Column 8: [Thao tác ⋮] (46px)
              SizedBox(
                width: 46,
                child: Center(child: menu),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Phần dùng chung cho hàng bảng (≥ 600dp) và thẻ (< 600dp)
// ─────────────────────────────────────────────────────────────────────────────

// Bảng: tên flex 3, 4 cột còn lại flex 2 — tiêu đề và hàng cùng tỉ lệ nên thẳng cột,
// giãn đều theo bề rộng (iPad dọc ~680dp tới máy tính ~1190dp sau thanh bên).
const _kHeadStyle = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _kInk);

Widget _flexCell(Widget child, {double gap = 8}) => Expanded(
      flex: 2,
      child: Padding(padding: EdgeInsets.only(right: gap), child: child),
    );

/// Icon theo danh mục khi món chưa có ảnh (đồng bộ màn Bán hàng).
Widget _catIcon(String? category, double size) {
  final (icon, color) = switch (category) {
    'Đồ uống' => (Icons.local_cafe_rounded, const Color(0xFF1565C0)),
    'Đồ ăn' => (Icons.restaurant_rounded, const Color(0xFFE65100)),
    'Tráng miệng' => (Icons.cake_rounded, const Color(0xFF880E4F)),
    _ => (Icons.fastfood_rounded, _kNavy),
  };
  return Icon(icon, size: size, color: color);
}

class _CategoryChip extends StatelessWidget {
  final String? category;
  final int maxLines;
  const _CategoryChip(this.category, {this.maxLines = 1});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
    decoration: BoxDecoration(
      color: _kNavy.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      category ?? 'Chung',
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        color: _kNavy,
        height: 1.2,
      ),
    ),
  );
}

class _SellingBadge extends StatelessWidget {
  final bool isSelling;
  const _SellingBadge(this.isSelling);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: isSelling ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(
        color: isSelling ? const Color(0xFFA5D6A7) : const Color(0xFFEF9A9A),
        width: 0.8,
      ),
    ),
    child: Text(
      isSelling ? 'Đang bán' : 'Tạm ngưng bán',
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: isSelling ? const Color(0xFF2E7D32) : _kRed,
        height: 1.2,
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// POPUP MENU ITEM ROW — Item trong PopupMenuButton
// ─────────────────────────────────────────────────────────────────────────────
class _PopupMenuItemRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  const _PopupMenuItemRow({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: color == _kRed ? _kRed : _kInk,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// FEATURE TOGGLE CARD — Bật/tắt tính năng Phiếu nhập
// ─────────────────────────────────────────────────────────────────────────────
class _FeatureToggleCard extends StatelessWidget {
  final bool enabled;
  final ValueChanged<bool> onToggle;
  final VoidCallback? onDismiss;

  const _FeatureToggleCard({
    required this.enabled,
    required this.onToggle,
    this.onDismiss,
  });

  static const _kViolet   = Color(0xFF5B21B6);
  static const _kVioletL  = Color(0xFF7C3AED);
  static const _kVioletBg = Color(0xFFF5F3FF);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: _kVioletBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: enabled ? _kVioletL.withValues(alpha: 0.35) : const Color(0xFFE5E7EB),
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: enabled ? _kVioletL : Colors.white,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              Icons.receipt_long_rounded,
              size: 16,
              color: enabled ? Colors.white : _kVioletL,
            ),
          ),
          const SizedBox(width: 10),
          // 2 dòng ngắn, cho xuống dòng: 1 dòng dài cũ bị cắt "Quản lý kho nâng cao (P…" trên màn 360dp.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Quản lý kho nâng cao',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _kViolet,
                  ),
                ),
                Text(
                  'Phiếu nhập hàng từ nhà cung cấp',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: _kViolet.withValues(alpha: 0.75),
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: enabled,
            onChanged: onToggle,
            activeColor: Colors.white,
            activeTrackColor: _kVioletL,
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: const Color(0xFFD1D5DB),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          if (onDismiss != null) ...[
            const SizedBox(width: 6),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onDismiss,
              child: const Padding(
                padding: EdgeInsets.all(4.0),
                child: Icon(Icons.close_rounded, size: 16, color: Color(0xFF9CA3AF)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PHIẾU NHẬP LIST TAB — Tab 4 khi bật tính năng
// ─────────────────────────────────────────────────────────────────────────────



class _PhieuNhapListTab extends ConsumerStatefulWidget {
  final VoidCallback onCreateNew;
  const _PhieuNhapListTab({required this.onCreateNew});
  @override
  ConsumerState<_PhieuNhapListTab> createState() => _PhieuNhapListTabState();
}

class _PhieuNhapListTabState extends ConsumerState<_PhieuNhapListTab> {
  static const _kViolet = Color(0xFF7C3AED);

  // Filter state
  String _filterPeriod = 'all'; // all | today | week | month | cancelled
  String? _filterSupplier;      // null = tất cả

  List<PurchaseOrderModel> _applyFilter(List<PurchaseOrderModel> orders) {
    // Nếu filter = 'cancelled' → chỉ hiện phiếu đã huỷ
    if (_filterPeriod == 'cancelled') {
      return orders.where((o) => o.status == 'cancelled').toList();
    }

    // Các filter khác: ẩn phiếu đã huỷ
    return orders.where((o) {
      if (o.status == 'cancelled') return false;

      // Lọc NCC
      if (_filterSupplier != null && _filterSupplier!.isNotEmpty) {
        if ((o.supplierName ?? '') != _filterSupplier) return false;
      }
      // Lọc kỳ
      if (_filterPeriod == 'all') return true;
      final dt = DateTime.tryParse(o.createdAt)?.toLocal();
      if (dt == null) return false;
      final now = DateTime.now();
      if (_filterPeriod == 'today') {
        return dt.year == now.year && dt.month == now.month && dt.day == now.day;
      }
      if (_filterPeriod == 'week') {
        return now.difference(dt).inDays <= 7;
      }
      if (_filterPeriod == 'month') {
        return dt.year == now.year && dt.month == now.month;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final posAsync = ref.watch(purchaseOrdersProvider);

    return posAsync.when(
      loading: () => const Center(child: CircularProgressIndicator(color: _kNavy)),
      error: (e, st) {
        AppLogger.error('inventory', 'Tải đơn nhập hàng thất bại: $e', e, st);
        return const Center(child: Text('Tải đơn nhập hàng thất bại. Hãy chụp lại báo chủ app.'));
      },
      data: (allOrders) {
        // Lấy danh sách NCC duy nhất
        final suppliers = allOrders
            .where((o) => o.supplierName?.isNotEmpty == true)
            .map((o) => o.supplierName!)
            .toSet()
            .toList();
        final filtered = _applyFilter(allOrders);

        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                child: Column(children: [

                  // ── Header row ───────────────────────────────────────────
                  Row(children: [
                    Text('Lịch sử nhập hàng',
                        style: GoogleFonts.plusJakartaSans(
                            fontSize: 16, fontWeight: FontWeight.w800,
                            color: const Color(0xFF1A1207))),
                    const Spacer(),
                    // Badge đã huỷ
                    GestureDetector(
                      onTap: () => setState(() =>
                          _filterPeriod = _filterPeriod == 'cancelled' ? 'all' : 'cancelled'),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: _filterPeriod == 'cancelled'
                              ? const Color(0xFFDC2626)
                              : const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.cancel_outlined, size: 12,
                              color: _filterPeriod == 'cancelled'
                                  ? Colors.white : const Color(0xFFDC2626)),
                          const SizedBox(width: 4),
                          Text('Đã huỷ',
                              style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11, fontWeight: FontWeight.w700,
                                  color: _filterPeriod == 'cancelled'
                                      ? Colors.white : const Color(0xFFDC2626))),
                        ]),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: widget.onCreateNew,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: Text('Tạo phiếu',
                          style: GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w700)),
                      style: FilledButton.styleFrom(
                        backgroundColor: _kViolet,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 10),

                  // ── Date filter card (luôn hiện, dim khi xem Đã huỷ) ────
                  Opacity(
                    opacity: _filterPeriod == 'cancelled' ? 0.4 : 1.0,
                    child: IgnorePointer(
                      ignoring: _filterPeriod == 'cancelled',
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF3F0FA),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(children: [
                          _segmentChip('Tất cả',   'all'),
                          _segmentChip('Hôm nay',  'today'),
                          _segmentChip('Tuần này', 'week'),
                          _segmentChip('Tháng',    'month'),
                          if (suppliers.isNotEmpty) ...[
                            Container(width: 1, height: 18, color: const Color(0xFFD8D3EE),
                                margin: const EdgeInsets.symmetric(horizontal: 2)),
                            _supplierDropdown(suppliers),
                          ],
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // ── Quản lý NCC ──────────────────────────────────────────
                  GestureDetector(
                    onTap: () => Navigator.push(context,
                        MaterialPageRoute(builder: (_) => const SupplierListScreen())),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE5E0F5)),
                      ),
                      child: Row(children: [
                        Container(
                          width: 28, height: 28,
                          decoration: BoxDecoration(
                            color: _kViolet.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.store_rounded, size: 14, color: _kViolet),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: Text('Quản lý nhà cung cấp',
                            style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w600,
                                color: const Color(0xFF1A1207)))),
                        const Icon(Icons.chevron_right_rounded, size: 16,
                            color: Color(0xFF9E9085)),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),

            if (filtered.isEmpty)
              SliverFillRemaining(
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(
                      _filterPeriod == 'cancelled'
                          ? Icons.cancel_outlined
                          : Icons.receipt_long_outlined,
                      size: 64,
                      color: const Color(0xFF9E9085).withOpacity(0.4)),
                    const SizedBox(height: 16),
                    Text(
                      _filterPeriod == 'cancelled'
                          ? 'Chưa có phiếu nào bị huỷ'
                          : allOrders.isEmpty
                              ? 'Chưa có phiếu nhập nào'
                              : 'Không có phiếu trong kỳ này',
                      style: GoogleFonts.plusJakartaSans(fontSize: 15,
                          color: const Color(0xFF9E9085),
                          fontWeight: FontWeight.w600)),
                    if (_filterPeriod != 'cancelled' && allOrders.isEmpty) ...[
                      const SizedBox(height: 8),
                      Text('Nhấn "Tạo phiếu" để bắt đầu',
                          style: GoogleFonts.plusJakartaSans(fontSize: 13,
                              color: const Color(0xFF9E9085))),
                    ],
                  ]),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 80),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => _PoCard(order: filtered[i])
                        .animate(delay: staggerDelay(i, 50))
                        .fadeIn(duration: 250.ms)
                        .slideY(begin: 0.05, end: 0),
                    childCount: filtered.length,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  // Chip dạng segmented control (dùng trong date filter card)
  Widget _segmentChip(String label, String value) {
    final active = _filterPeriod == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _filterPeriod = value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: active ? [
              BoxShadow(color: Colors.black.withOpacity(0.08),
                  blurRadius: 6, offset: const Offset(0, 2)),
            ] : [],
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? _kViolet : const Color(0xFF8B80A8))),
        ),
      ),
    );
  }

  Widget _filterChip(String label, String value,
      {Color? activeColor}) {
    final active = _filterPeriod == value;
    final color  = activeColor ?? _kViolet;
    return GestureDetector(
      onTap: () => setState(() => _filterPeriod = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? color : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? color : const Color(0xFFE5E0F5)),
        ),
        child: Text(label,
            style: GoogleFonts.plusJakartaSans(
                fontSize: 12, fontWeight: FontWeight.w600,
                color: active ? Colors.white : const Color(0xFF6B7280))),
      ),
    );
  }

  Widget _supplierDropdown(List<String> suppliers) {
    final active = _filterSupplier != null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: active ? _kViolet.withOpacity(0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          value: _filterSupplier,
          isDense: true,
          icon: Icon(Icons.expand_more_rounded, size: 14,
              color: active ? _kViolet : const Color(0xFF8B80A8)),
          hint: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.store_rounded, size: 11,
                color: const Color(0xFF8B80A8)),
            const SizedBox(width: 3),
            Text('NCC', style: GoogleFonts.plusJakartaSans(
                fontSize: 11.5, color: const Color(0xFF8B80A8),
                fontWeight: FontWeight.w500)),
          ]),
          items: [
            DropdownMenuItem<String?>(
              value: null,
              child: Text('Tất cả NCC',
                  style: GoogleFonts.plusJakartaSans(fontSize: 12)),
            ),
            ...suppliers.map((s) => DropdownMenuItem<String?>(
              value: s,
              child: Text(s, style: GoogleFonts.plusJakartaSans(fontSize: 12)),
            )),
          ],
          onChanged: (v) => setState(() => _filterSupplier = v),
          selectedItemBuilder: (_) => [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.store_rounded, size: 11, color: _kViolet),
              const SizedBox(width: 3),
              Text('NCC', style: GoogleFonts.plusJakartaSans(
                  fontSize: 11.5, color: _kViolet,
                  fontWeight: FontWeight.w700)),
            ]),
            ...suppliers.map((s) => Text(s,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 11, color: _kViolet,
                    fontWeight: FontWeight.w700))),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PO CARD
// ─────────────────────────────────────────────────────────────────────────────
class _PoCard extends StatelessWidget {
  final PurchaseOrderModel order;
  const _PoCard({required this.order});

  static const _kViolet = Color(0xFF7C3AED);
  static const _kNavy   = Color(0xFF1C2151);
  static const _kGreen  = Color(0xFF059669);
  static const _kMuted  = Color(0xFF9E9085);
  static const _kRed    = Color(0xFFDC2626);

  @override
  Widget build(BuildContext context) {
    final date = DateTime.tryParse(order.createdAt)?.toLocal();
    final dateStr = date != null
        ? '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}  ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}'
        : '—';

    final hasSupplier = order.supplierName?.isNotEmpty == true;
    final itemCount   = order.items.length;
    final isCancelled = order.status == 'cancelled';

    final itemSummary = order.items.take(3).map((i) {
      final qty = i.quantity % 1 == 0
          ? i.quantity.toInt().toString()
          : i.quantity.toStringAsFixed(1);
      return '${i.productName} ×$qty';
    }).join(' · ');
    final hasMore = order.items.length > 3;

    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => PoDetailScreen(po: order)),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: isCancelled ? const Color(0xFFF9F9F9) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: isCancelled
                  ? const Color(0xFFE5E5E5)
                  : const Color(0xFFEDE7FE)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 10, offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(children: [
          // Top row
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            decoration: BoxDecoration(
              color: isCancelled
                  ? const Color(0xFFF5F5F5)
                  : const Color(0xFFF9F7FF),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Row(children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(
                  color: isCancelled
                      ? Colors.grey.withOpacity(0.15)
                      : _kViolet.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.receipt_long_rounded,
                    color: isCancelled ? Colors.grey : _kViolet, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(dateStr, style: GoogleFonts.plusJakartaSans(
                    fontSize: 12, color: _kMuted, fontWeight: FontWeight.w500)),
                Text('$itemCount sản phẩm nhập',
                    style: GoogleFonts.plusJakartaSans(fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: isCancelled ? Colors.grey : _kNavy)),
              ])),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(fmtVnd(order.totalAmount), // phiếu nhập: đủ số
                    style: GoogleFonts.plusJakartaSans(
                        fontSize: 16, fontWeight: FontWeight.w900,
                        color: isCancelled ? Colors.grey : _kViolet,
                        decoration: isCancelled
                            ? TextDecoration.lineThrough : null)),
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: isCancelled
                        ? Colors.grey.shade200
                        : const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(isCancelled ? 'Đã huỷ' : 'Đã nhập',
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 10.5,
                          color: isCancelled ? Colors.grey.shade600 : _kGreen,
                          fontWeight: FontWeight.w700)),
                ),
              ]),
            ]),
          ),

          // Bottom: supplier + items
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.store_rounded, size: 13,
                    color: hasSupplier ? _kViolet : _kMuted),
                const SizedBox(width: 6),
                Text(
                  hasSupplier ? order.supplierName! : 'Không có nhà cung cấp',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    fontWeight: hasSupplier ? FontWeight.w700 : FontWeight.w500,
                    color: hasSupplier ? _kNavy : _kMuted,
                  ),
                ),
              ]),
              if (itemSummary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.inventory_2_rounded, size: 13, color: _kMuted),
                  const SizedBox(width: 6),
                  Expanded(child: Text(
                    hasMore ? '$itemSummary  +${order.items.length - 3} thêm' : itemSummary,
                    style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kMuted,
                        fontWeight: FontWeight.w500),
                    maxLines: 2, overflow: TextOverflow.ellipsis,
                  )),
                ]),
              ],
              if (order.note?.isNotEmpty == true) ...[
                const SizedBox(height: 6),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.notes_rounded, size: 13, color: _kMuted),
                  const SizedBox(width: 6),
                  Expanded(child: Text(order.note!,
                      style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kMuted,
                          fontStyle: FontStyle.italic),
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
                ]),
              ],
              // Tap hint
              const SizedBox(height: 8),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                Text('Xem chi tiết',
                    style: GoogleFonts.plusJakartaSans(fontSize: 11, color: _kViolet,
                        fontWeight: FontWeight.w600)),
                const Icon(Icons.chevron_right_rounded, size: 14, color: _kViolet),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// STOCK CARD — 1 món trong danh sách thẻ (màn < 600dp, vd máy POS Sunmi V3)
// ─────────────────────────────────────────────────────────────────────────────
class _StockCard extends StatelessWidget {
  final StockItem item;
  final bool byRecipe; // món có công thức: bán chỉ trừ nguyên liệu, số tồn của món không dùng
  final bool isSelected;
  final bool showCheckbox;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget menu; // nút ⋮ (_StockListState._buildItemMenu)

  const _StockCard({
    required this.item,
    this.byRecipe = false,
    required this.isSelected,
    required this.showCheckbox,
    required this.onTap,
    this.onLongPress,
    required this.menu,
  });

  @override
  Widget build(BuildContext context) {
    final stockColor = byRecipe
        ? _kMuted
        : switch (item.status) {
            StockStatus.outOfStock => _kRed,
            StockStatus.low => _kOrange,
            StockStatus.ok => _kGreen,
            StockStatus.untracked => _kMuted,
          };
    final fallback = _catIcon(item.category, 22);
    return Semantics(
      selected: showCheckbox ? isSelected : null, // ô tích là icon → báo trạng thái cho trình đọc màn hình
      child: Material(
        color: isSelected ? const Color(0xFFEFF6FF) : Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: isSelected ? _kNavy.withValues(alpha: 0.45) : _kBorder,
            width: isSelected ? 1.4 : 0.8,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 0, 8),
            child: Row(
              children: [
                // Đang chọn nhiều: ô tích thế chỗ ảnh (cùng 44dp) → chữ không bị đẩy hẹp lại.
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 44,
                    height: 44,
                    color: _kBg,
                    child: showCheckbox
                        ? Icon(
                            isSelected
                                ? Icons.check_box_rounded
                                : Icons.check_box_outline_blank_rounded,
                            size: 26,
                            color: isSelected ? _kNavy : _kMuted,
                          )
                        : item.imageUrl != null && item.imageUrl!.isNotEmpty
                        ? Image.network(
                            item.imageUrl!,
                            fit: BoxFit.cover,
                            cacheWidth: 132, // ~44dp × 3: giải mã ảnh nhỏ, đỡ RAM máy POS khi cuộn dài
                            errorBuilder: (_, _, _) => fallback,
                          )
                        : fallback,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: _kInk,
                          height: 1.25,
                        ),
                      ),
                      // Ô tìm vẫn khớp theo SKU: hiện mã để biết vì sao món này ra trong kết quả.
                      if ((item.sku ?? '').isNotEmpty)
                        Text(
                          item.sku!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: _kMuted),
                        ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(children: [
                                const TextSpan(
                                  text: 'Tồn: ',
                                  style: TextStyle(fontSize: 11.5, color: _kMuted),
                                ),
                                TextSpan(
                                  text: byRecipe ? 'Theo công thức' : item.stockLabel,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: stockColor,
                                  ),
                                ),
                                // min 0 = không theo dõi tồn (đã hiện bằng màu/nhãn) → bỏ cho đủ chỗ.
                                if (item.minStock > 0 && !byRecipe)
                                  TextSpan(
                                    text: '  ·  min ${fmtQty(item.minStock)}',
                                    style: const TextStyle(fontSize: 11.5, color: _kMuted),
                                  ),
                              ]),
                              style: const TextStyle(height: 1.2),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            fmtVnd(item.sellPrice),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: _kInk,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Flexible(child: _CategoryChip(item.category)),
                          const SizedBox(width: 6),
                          _SellingBadge(item.isAvailable && item.isActive),
                        ],
                      ),
                    ],
                  ),
                ),
                menu,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ADJUST DIALOG — Điều chỉnh tồn kho
// ─────────────────────────────────────────────────────────────────────────────
class _AdjustDialog extends ConsumerStatefulWidget {
  final StockItem item;
  const _AdjustDialog({required this.item});

  @override
  ConsumerState<_AdjustDialog> createState() => _AdjustDialogState();
}

class _AdjustDialogState extends ConsumerState<_AdjustDialog> {
  final _qtyCtrl = TextEditingController();
  String _reason = 'adjustment';
  bool _isNegative = true;
  bool _loading = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Điều chỉnh tồn kho',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          Text(widget.item.name,
            style: const TextStyle(fontSize: 13, color: _kMuted,
              fontWeight: FontWeight.w400)),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // +/- toggle
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _isNegative = true),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: _isNegative ? _kRed : _kBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _isNegative ? _kRed : _kBorder),
                    ),
                    child: Center(
                      child: Text('− Xuất kho',
                        style: TextStyle(
                          color: _isNegative ? Colors.white : _kMuted,
                          fontWeight: FontWeight.w700, fontSize: 13,
                        )),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _isNegative = false),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: !_isNegative ? _kGreen : _kBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: !_isNegative ? _kGreen : _kBorder),
                    ),
                    child: Center(
                      child: Text('+ Thêm vào',
                        style: TextStyle(
                          color: !_isNegative ? Colors.white : _kMuted,
                          fontWeight: FontWeight.w700, fontSize: 13,
                        )),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _qtyCtrl,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              hintText: 'Số lượng (${widget.item.unit})',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12)),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 12),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _reason,
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12)),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 12),
            ),
            items: const [
              DropdownMenuItem(
                value: 'adjustment', child: Text('Điều chỉnh tồn kho')),
              DropdownMenuItem(value: 'waste', child: Text('Hao hụt')),
              DropdownMenuItem(value: 'damaged', child: Text('Hư hỏng')),
              DropdownMenuItem(value: 'transfer', child: Text('Chuyển kho')),
            ],
            onChanged: (v) => setState(() => _reason = v!),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Huỷ'),
        ),
        ElevatedButton(
          onPressed: _loading ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: _kNavy,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10)),
          ),
          child: _loading
              ? const SizedBox(width: 18, height: 18,
                  child: CircularProgressIndicator(
                    color: Colors.white, strokeWidth: 2))
              : const Text('Xác nhận'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    final qty = double.tryParse(_qtyCtrl.text) ?? 0;
    if (qty <= 0) return;

    setState(() => _loading = true);
    try {
      await ref.read(khoRepositoryProvider).adjustStock(
        productId: widget.item.id,
        quantity: _isNegative ? -qty : qty,
        reason: _reason,
      );
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// HISTORY SHEET — Lịch sử biến động 1 sản phẩm
// ─────────────────────────────────────────────────────────────────────────────
class _HistorySheet extends ConsumerWidget {
  final StockItem item;
  const _HistorySheet({required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final movementsAsync = ref.watch(productMovementsProvider(item.id));

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.7,
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
            child: Column(
              children: [
                Container(width: 40, height: 4,
                  decoration: BoxDecoration(
                    color: _kBorder,
                    borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Lịch sử biến động',
                          style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800,
                            color: _kInk)),
                        Text(item.name,
                          style: const TextStyle(fontSize: 13, color: _kMuted)),
                      ],
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Đóng',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, color: _kMuted),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: _kBorder),
          Expanded(
            child: movementsAsync.when(
              loading: () => const Center(
                child: CircularProgressIndicator(color: _kNavy)),
              error: (e, st) {
                AppLogger.error('inventory', 'Tải biến động kho thất bại: $e', e, st);
                return const Center(child: Text('Tải biến động thất bại. Hãy chụp lại báo chủ app.'));
              },
              data: (movements) => movements.isEmpty
                  ? const Center(
                      child: Text('Chưa có biến động nào',
                        style: TextStyle(color: _kMuted, fontSize: 14)))
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: movements.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: _kBorder),
                      itemBuilder: (_, i) {
                        final m = movements[i];
                        final isIn = m.delta > 0;
                        final dt = parseServerTime(m.createdAt) ?? DateTime.now();

                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              Container(
                                width: 38, height: 38,
                                decoration: BoxDecoration(
                                  color: isIn
                                      ? const Color(0xFFE8F5E9)
                                      : const Color(0xFFFFEBEE),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  isIn
                                    ? Icons.add_circle_rounded
                                    : Icons.remove_circle_rounded,
                                  size: 20,
                                  color: isIn ? _kGreen : _kRed,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.formatDelta(m.delta),
                                      style: TextStyle(
                                        fontSize: 14, fontWeight: FontWeight.w800,
                                        color: isIn ? _kGreen : _kRed,
                                      ),
                                    ),
                                    Text(
                                      m.note ?? (isIn ? 'Nhập hàng' : 'Xuất kho'),
                                      style: const TextStyle(
                                        fontSize: 12, color: _kMuted),
                                    ),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                            '${dt.day}/${dt.month} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}',
                                    style: const TextStyle(
                                      fontSize: 11, color: _kMuted),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  String _fmt(int v) => v.toString().replaceAllMapped(
    RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
}

// ─────────────────────────────────────────────────────────────────────────────
// RECENT MOVEMENTS SHEET — Tất cả biến động gần đây
// ─────────────────────────────────────────────────────────────────────────────
class _RecentMovementsSheet extends ConsumerWidget {
  const _RecentMovementsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final movAsync = ref.watch(recentMovementsProvider);
    final stockAsync = ref.watch(allStockProvider);

    // Build lookup maps: productId → name, productId → món (đơn vị + quy cách để ghi số như tồn)
    final nameMap = <String, String>{};
    final itemMap = <String, StockItem>{};
    stockAsync.whenData((list) {
      for (final s in list) {
        nameMap[s.id] = s.name;
        itemMap[s.id] = s;
      }
    });

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _kNavy.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.history_rounded,
                      size: 18, color: _kNavy),
                ),
                const SizedBox(width: 10),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Biến động kho',
                      style: TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800, color: _kInk)),
                    Text('Lịch sử nhập / xuất gần nhất',
                      style: TextStyle(fontSize: 11, color: _kMuted)),
                  ],
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Đóng',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, color: _kMuted),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: _kBorder),
          Expanded(
            child: movAsync.when(
              loading: () => const Center(child: CircularProgressIndicator(color: _kNavy)),
              error: (e, st) {
                AppLogger.error('inventory', 'Tải biến động món thất bại: $e', e, st);
                return const Center(child: Text('Tải biến động thất bại. Hãy chụp lại báo chủ app.'));
              },
              data: (movements) => movements.isEmpty
                  ? const Center(child: Text('Chưa có biến động nào',
                    style: TextStyle(color: _kMuted)))
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: movements.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: _kBorder),
                      itemBuilder: (_, i) {
                        final m = movements[i];
                        final isIn = m.delta > 0;
                        final dt = parseServerTime(m.createdAt) ?? DateTime.now();
                        // Lấy tên SP từ map, fallback 'Không rõ'
                        final productName =
                            nameMap[m.productId] ?? 'Không rõ';
                        final reasonLabel = _reasonLabel(m.reason);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              Icon(
                                isIn ? Icons.add_circle_rounded
                                     : Icons.remove_circle_rounded,
                                color: isIn ? _kGreen : _kRed,
                                size: 22,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(productName,
                                      style: const TextStyle(
                                        fontSize: 13, fontWeight: FontWeight.w700,
                                        color: _kInk)),
                                    Row(children: [
                                      if (reasonLabel.isNotEmpty) ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: isIn
                                                ? _kGreen.withValues(alpha: 0.1)
                                                : _kRed.withValues(alpha: 0.1),
                                            borderRadius: BorderRadius.circular(6)),
                                          child: Text(reasonLabel,
                                            style: TextStyle(
                                              fontSize: 10, fontWeight: FontWeight.w600,
                                              color: isIn ? _kGreen : _kRed)),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      Text(
                                              '${dt.day}/${dt.month} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}',
                                        style: const TextStyle(
                                          fontSize: 11, color: _kMuted)),
                                    ]),
                                  ],
                                ),
                              ),
                              Text(
                                itemMap[m.productId]?.formatDelta(m.delta) ?? fmtDelta(m.delta, ''),
                                style: TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w800,
                                  color: isIn ? _kGreen : _kRed)),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  String _reasonLabel(String reason) => reasonLabel(reason);

  String _fmt(int v) => v.toString().replaceAllMapped(
    RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
}

// ─────────────────────────────────────────────────────────────────────────────
// HELPERS
// ─────────────────────────────────────────────────────────────────────────────
class _TabLabel extends StatelessWidget {
  final String text;
  final int count;
  final Color color;
  const _TabLabel(this.text, this.count, {required this.color});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(text),
      if (count > 0) ...[
        const SizedBox(width: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text('$count',
            style: const TextStyle(
              fontSize: 10, fontWeight: FontWeight.w800,
              color: Colors.white)),
        ),
      ],
    ],
  );
}

class _HeaderStat extends StatelessWidget {
  final String value;
  final String label;
  final IconData icon;
  final bool highlight;
  final Color highlightColor;
  final bool compact; // màn hẹp: không icon, nhường chỗ cho chữ
  final int flex;

  const _HeaderStat({
    required this.value,
    required this.label,
    required this.icon,
    this.highlight = false,
    this.highlightColor = const Color(0xFFFF6F00),
    this.compact = false,
    this.flex = 1,
  });

  @override
  Widget build(BuildContext context) => Expanded(
    flex: flex,
    child: Container(
      padding: EdgeInsets.symmetric(vertical: 6, horizontal: compact ? 6 : 8),
      decoration: BoxDecoration(
        color: highlight
            ? highlightColor.withValues(alpha: 0.15)
            : const Color(0x1AFFFFFF),
        borderRadius: BorderRadius.circular(10),
        border: highlight
            ? Border.all(color: highlightColor.withValues(alpha: 0.4))
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact) ...[
            Icon(icon, size: 16,
              color: highlight ? highlightColor : Colors.white70),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // FittedBox: số/nhãn dài hơn ô thì thu nhỏ chữ, không cắt thành "Sản p…".
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(value,
                    style: TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w900,
                      color: highlight ? highlightColor : Colors.white,
                      letterSpacing: -0.3,
                    ),
                    maxLines: 1,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(label,
                    style: TextStyle(
                      fontSize: 9.5, fontWeight: FontWeight.w500,
                      color: highlight
                          ? highlightColor.withValues(alpha: 0.9)
                          : Colors.white70,
                    ),
                    maxLines: 1,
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

// ─────────────────────────────────────────────────────────────────────────────
// EDIT / ADD PRODUCT SHEET
// ─────────────────────────────────────────────────────────────────────────────
class _EditProductSheet extends StatefulWidget {
  final StockItem? product;
  final List<String>? initialCustomCategories;
  final Future<void> Function(
    String name, double price, double cost,
    String cat, String unit, double minStock,
    {String? imageUrl, bool isTopping, String toppingUnit, String stationCode,
     double conversionRate, String conversionUnit,
     double parStock, int? shelfLifeHours}) onSaved;
  final Future<void> Function()? onDelete;

  const _EditProductSheet({
    required this.product,
    this.initialCustomCategories,
    required this.onSaved,
    this.onDelete,
  });

  @override
  State<_EditProductSheet> createState() => _EditProductSheetState();
}

class _EditProductSheetState extends State<_EditProductSheet>
    with SingleTickerProviderStateMixin {
  final _formKey    = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _costCtrl;
  late final TextEditingController _catCtrl;
  late final TextEditingController _minStockCtrl;
  late final TextEditingController _parStockCtrl;
  late final TextEditingController _shelfLifeHoursCtrl;
  late String _selectedUnit;
  late bool _hasConversion;
  late final TextEditingController _conversionRateCtrl;
  late String _conversionUnit;
  List<String> _customCats = [];
  bool _saving = false;

  // ── Image state ────────────────────────────────────────────────────
  String? _existingImageUrl;
  Uint8List? _previewBytes;
  XFile? _pickedFile;
  bool _aiLoading = false;
  String? _imageError;
  final _imgSvc = ProductImageService();

  // ── Topping state ──────────────────────────────────────────────────
  bool _isTopping = false;
  String _toppingUnit = 'viên';
  late String _selectedStationCode;
  TabController? _tabCtrl;
  // Khi sản phẩm là món chính → list toppings có thể chọn
  List<Map<String, dynamic>> _linkedToppings = [];
  List<Map<String, dynamic>> _allToppings = [];
  // Khi sản phẩm là topping → list món chính có thể gắn vào
  List<String> _linkedProductIds = [];
  List<Map<String, dynamic>> _allMainProducts = [];
  bool _loadingToppings = false;

  static const _kNavy   = Color(0xFF1E1C5E);
  static const _kNavyL  = Color(0xFF2D2B8A);
  static const _kOrange = Color(0xFFE85D20);
  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted  = Color(0xFF9E9085);
  static const _kBg     = Color(0xFFFAF7F2);
  static const _kRed    = Color(0xFFC62828);
  static const _kGreen  = Color(0xFF2E7D32);

  static const _cats  = ['Đồ ăn','Đồ uống','Tráng miệng','Combo','Nguyên liệu','Bán thành phẩm','Khác'];
  static const _units = ['phần','ly','tô','cái','hộp','lon','chai','gói','kg','g','ml','lít'];
  static const _toppingUnits = ['viên','phần','ml','g','muỗng','thìa'];

  bool get _isEdit => widget.product != null;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _nameCtrl      = TextEditingController(text: p?.name ?? '');
    _priceCtrl     = TextEditingController(
        text: p != null && p.sellPrice > 0
            ? p.sellPrice.toStringAsFixed(0) : '');
    _costCtrl      = TextEditingController(
        text: p != null && p.costPrice > 0
            ? p.costPrice.toStringAsFixed(0) : '');
    _catCtrl       = TextEditingController(
        text: (p?.category != null && p!.category!.isNotEmpty)
            ? p.category!
            : (p?.productType == 'semi_finished'
                ? 'Bán thành phẩm'
                : p?.productType == 'ingredient'
                    ? 'Nguyên liệu'
                    : ''));
    _minStockCtrl  = TextEditingController(
        text: p != null && p.minStock > 0
            ? p.minStock.toStringAsFixed(0) : '');
    _parStockCtrl  = TextEditingController(
        text: p != null && p.parStock > 0
            ? (p.parStock % 1 == 0 ? p.parStock.toInt().toString() : p.parStock.toString())
            : '');
    _shelfLifeHoursCtrl = TextEditingController(
        text: (p?.shelfLifeHours != null && p!.shelfLifeHours! > 0)
            ? p.shelfLifeHours!.toString()
            : '');
    _selectedUnit  = p?.unit ?? 'phần';
    _isTopping     = p?.isTopping ?? false;
    _toppingUnit   = p?.toppingUnit ?? 'viên';
    _selectedStationCode = p?.stationCode ?? 'bep_nong';

    _hasConversion = (p != null && p.conversionRate > 0);
    _conversionRateCtrl = TextEditingController(
        text: p != null && p.conversionRate > 0
            ? (p.conversionRate % 1 == 0 ? p.conversionRate.toInt().toString() : p.conversionRate.toString())
            : '385');
    _conversionUnit = (p != null && p.conversionUnit.isNotEmpty) ? p.conversionUnit : 'ml';

    final initialCats = <String>{};
    if (widget.initialCustomCategories != null) {
      initialCats.addAll(widget.initialCustomCategories!);
    }
    final existingCat = p?.category ?? '';
    if (existingCat.isNotEmpty &&
        !const ['Đồ ăn','Đồ uống','Tráng miệng','Combo','Nguyên liệu','Bán thành phẩm','Topping','Khác'].contains(existingCat)) {
      initialCats.add(existingCat);
    }
    _customCats = initialCats.toList();
    _loadPersistedCustomCategories();

    _existingImageUrl = p?.imageUrl;
    if (_isEdit && !(p?.isTopping ?? false)) {
      _tabCtrl = TabController(length: 2, vsync: this);
      _loadToppingData();
    }
    // Nếu sản phẩm là topping → load danh sách món chính để gắn
    if (_isEdit && (p?.isTopping ?? false)) {
      _loadMainProductsForTopping();
    }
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
      debugPrint('[EditProduct] _loadPersistedCustomCategories error: $e');
    }
  }

  Future<void> _persistCustomCategories() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storeId = prefs.getString('auth_store_id') ?? 'default';
      await prefs.setStringList('custom_categories_$storeId', _customCats);
    } catch (e) {
      debugPrint('[EditProduct] _persistCustomCategories error: $e');
    }
  }

  Future<void> _loadToppingData() async {
    if (!mounted) return;
    setState(() => _loadingToppings = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final storeId = prefs.getString('auth_store_id') ?? '';
      if (storeId.isEmpty) return;
      final allRows = await Supabase.instance.client
          .from('products')
          .select('id, name, sell_price, unit, topping_unit')
          .eq('store_id', storeId)
          .eq('is_topping', true)
          .eq('is_deleted', false)
          .order('name');
      _allToppings = List<Map<String, dynamic>>.from(allRows as List);
      if (_isEdit && widget.product != null) {
        final linkRows = await Supabase.instance.client
            .from('product_topping_links')
            .select('topping_id')
            .eq('product_id', widget.product!.id);
        final linkedIds = (linkRows as List)
            .map((r) => r['topping_id'] as String)
            .toSet();
        _linkedToppings = _allToppings
            .where((t) => linkedIds.contains(t['id'] as String))
            .toList();
      }
    } catch (e) {
      debugPrint('[EditProduct] _loadToppingData error: $e');
    } finally {
      if (mounted) setState(() => _loadingToppings = false);
    }
  }

  // Load danh sách món chính + linked ids (khi sản phẩm là topping)
  Future<void> _loadMainProductsForTopping() async {
    if (!mounted) return;
    setState(() => _loadingToppings = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final storeId = prefs.getString('auth_store_id') ?? '';
      if (storeId.isEmpty) return;
      // Tất cả sản phẩm chính (không phải topping)
      final allRows = await Supabase.instance.client
          .from('products')
          .select('id, name, category')
          .eq('store_id', storeId)
          .eq('is_topping', false)
          .eq('is_deleted', false)
          .neq('category', 'Nguyên liệu')
          .order('name');
      _allMainProducts = List<Map<String, dynamic>>.from(allRows as List);
      // Đã link vào những món nào
      if (_isEdit && widget.product != null) {
        final linkRows = await Supabase.instance.client
            .from('product_topping_links')
            .select('product_id')
            .eq('topping_id', widget.product!.id);
        _linkedProductIds = (linkRows as List)
            .map((r) => r['product_id'] as String).toList();
      }
    } catch (e) {
      debugPrint('[EditProduct] _loadMainProductsForTopping error: $e');
    } finally {
      if (mounted) setState(() => _loadingToppings = false);
    }
  }

  // Toggle gắn/bỏ gắn topping vào 1 món chính (từ phía topping)
  Future<void> _toggleProductLink(String productId) async {
    if (widget.product == null) return;
    final toppingId = widget.product!.id;
    final isLinked = _linkedProductIds.contains(productId);
    try {
      if (isLinked) {
        await Supabase.instance.client
            .from('product_topping_links')
            .delete()
            .eq('product_id', productId)
            .eq('topping_id', toppingId);
        if (mounted) setState(() => _linkedProductIds.remove(productId));
      } else {
        await Supabase.instance.client
            .from('product_topping_links')
            .upsert(
              {'product_id': productId, 'topping_id': toppingId},
              onConflict: 'product_id,topping_id',
            );
        if (mounted) setState(() => _linkedProductIds.add(productId));
      }
      HapticFeedback.lightImpact();
    } catch (e, st) {
      AppLogger.error('inventory', 'Lỗi gắn topping: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Gắn topping thất bại. Hãy chụp lại báo chủ app.',
            style: TextStyle(color: Colors.white, fontSize: 12)),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
        ));
      }
    }
  }

  Future<void> _toggleToppingLink(Map<String, dynamic> topping) async {
    final toppingId = topping['id'] as String;
    final productId = widget.product!.id;
    final isLinked = _linkedToppings.any((t) => t['id'] == toppingId);
    try {
      if (isLinked) {
        await Supabase.instance.client
            .from('product_topping_links')
            .delete()
            .eq('product_id', productId)
            .eq('topping_id', toppingId);
        setState(() => _linkedToppings.removeWhere((t) => t['id'] == toppingId));
      } else {
        await Supabase.instance.client
            .from('product_topping_links')
            .upsert(
              {'product_id': productId, 'topping_id': toppingId},
              onConflict: 'product_id,topping_id',
            );
        setState(() => _linkedToppings.add(topping));
      }
      HapticFeedback.lightImpact();
    } catch (e) {
      debugPrint('[EditProduct] _toggleToppingLink error: $e');
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose(); _priceCtrl.dispose(); _costCtrl.dispose();
    _catCtrl.dispose(); _minStockCtrl.dispose();
    _parStockCtrl.dispose(); _shelfLifeHoursCtrl.dispose();
    _conversionRateCtrl.dispose();
    _tabCtrl?.dispose();
    super.dispose();
  }


  // ── Image helpers ──────────────────────────────────────────────

  Future<void> _pickImage(ImageSource source) async {
    final file = source == ImageSource.gallery
        ? await _imgSvc.pickFromGallery()
        : await _imgSvc.pickFromCamera();
    if (file == null) return;
    final bytes = await file.readAsBytes();
    setState(() { _pickedFile = file; _previewBytes = bytes; _imageError = null; });
  }

  Future<void> _generateWithAI() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _imageError = 'Nhập tên sản phẩm trước');
      return;
    }
    setState(() { _aiLoading = true; _imageError = null; });
    try {
      // Tìm ảnh từ Cook.ai library
      final uri = Uri.parse(
        'https://cook.ai.vn/api/recipes/?action=search&q=${Uri.encodeComponent(name)}&limit=9');
      final res = await http.get(uri, headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) throw Exception('Không kết nối được Cook.ai');

      final List<dynamic> data = jsonDecode(res.body);
      if (data.isEmpty) {
        setState(() => _imageError = 'Không tìm thấy ảnh phù hợp trong thư viện');
        return;
      }
      setState(() => _aiLoading = false);

      // Hiện bottom sheet chọn ảnh
      if (!mounted) return;
      final picked = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _CookAiPickerSheet(recipes: data),
      );
      if (picked == null) return;

      // Download ảnh đã chọn
      final imageUrl = picked['imageUrl'] as String;
      final imgRes = await http.get(Uri.parse(imageUrl))
          .timeout(const Duration(seconds: 15));
      if (imgRes.statusCode == 200) {
        setState(() { _previewBytes = imgRes.bodyBytes; _pickedFile = null; });
      } else {
        setState(() => _imageError = 'Không tải được ảnh');
      }
    } catch (e) {
      setState(() => _imageError = e.toString().replaceAll('Exception: ', ''));
    } finally {
      setState(() => _aiLoading = false);
    }
  }

  void _clearImage() => setState(() {
    _previewBytes = null; _pickedFile = null; _existingImageUrl = null;
  });

  @override
  Widget build(BuildContext context) {
    final mainContent = Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Header ──────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [_kNavy, _kNavyL],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28)),
              ),
              child: Column(children: [
                Center(child: Container(
                  width: 40, height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2)),
                )),
                const SizedBox(height: 14),
                Row(children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10)),
                    child: Icon(
                      _isEdit
                          ? Icons.edit_rounded
                          : Icons.add_box_rounded,
                      color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    _isEdit
                        ? 'Sửa sản phẩm'
                        : 'Thêm sản phẩm mới',
                    style: const TextStyle(
                      color: Colors.white, fontSize: 17,
                      fontWeight: FontWeight.w800)),
                  if (_isEdit) ...[ const Spacer(),
                    Text(widget.product!.name,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12)),
                  ],
                ]),
              ]),
            ),

            // ── Form ────────────────────────────────────────────────
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ── Ảnh sản phẩm ───────────────────────
                      _ProductImageSection(
                        previewBytes: _previewBytes,
                        existingUrl: _existingImageUrl,
                        aiLoading: _aiLoading,
                        error: _imageError,
                        onPickGallery: () => _pickImage(ImageSource.gallery),
                        onPickCamera: () => _pickImage(ImageSource.camera),
                        onAiGenerate: _generateWithAI,
                        onClear: _clearImage,
                      ),
                      const SizedBox(height: 12),

                      // Tên
                      _PField(ctrl: _nameCtrl, label: 'Tên sản phẩm *',
                        icon: Icons.restaurant_menu_rounded, color: _kNavy,
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Vui lòng nhập tên' : null),
                      const SizedBox(height: 12),

                      // Giá bán + giá vốn
                      // Nguyên liệu / Bán thành phẩm không cần giá bán (dùng nội bộ)
                      Builder(builder: (ctx) {
                        final isIngredient = _catCtrl.text == 'Nguyên liệu' ||
                            _catCtrl.text == 'Bán thành phẩm';
                        return Row(children: [
                          Expanded(child: _PField(
                            ctrl: _priceCtrl,
                            label: isIngredient ? 'Giá bán (đ) — không bắt buộc' : 'Giá bán (đ) *',
                            icon: Icons.sell_rounded,
                            color: isIngredient ? _kMuted : _kOrange,
                            keyboard: TextInputType.number,
                            validator: isIngredient
                                ? null  // Nguyên liệu: không validate giá bán
                                : (v) {
                                    final n = double.tryParse((v ?? '').replaceAll(',',''));
                                    return (n == null || n <= 0) ? 'Giá > 0' : null;
                                  })),
                          const SizedBox(width: 10),
                          Expanded(child: _PField(
                            ctrl: _costCtrl, label: 'Giá vốn (đ)',
                            icon: Icons.shopping_basket_rounded, color: _kMuted,
                            keyboard: TextInputType.number)),
                        ]);
                      }),
                      const SizedBox(height: 12),

                      // Tồn kho tối thiểu + Mức tồn mục tiêu (Par) / HSD cho NL & BTP
                      Builder(builder: (ctx) {
                        final isKhoMaterial = _catCtrl.text == 'Nguyên liệu' ||
                            _catCtrl.text == 'Bán thành phẩm';
                        if (!isKhoMaterial) {
                          return _PField(ctrl: _minStockCtrl, label: 'Tồn tối thiểu (cảnh báo)',
                            icon: Icons.warning_amber_rounded,
                            color: const Color(0xFFE65100),
                            keyboard: TextInputType.number);
                        }
                        return Column(children: [
                          Row(children: [
                            Expanded(child: _PField(
                              ctrl: _minStockCtrl,
                              label: 'Tồn tối thiểu',
                              icon: Icons.warning_amber_rounded,
                              color: const Color(0xFFE65100),
                              keyboard: const TextInputType.numberWithOptions(decimal: true),
                            )),
                            const SizedBox(width: 10),
                            Expanded(child: _PField(
                              ctrl: _parStockCtrl,
                              label: 'Tồn mục tiêu (Par)',
                              icon: Icons.trending_up_rounded,
                              color: _kNavy,
                              keyboard: const TextInputType.numberWithOptions(decimal: true),
                            )),
                          ]),
                          const SizedBox(height: 10),
                          _PField(
                            ctrl: _shelfLifeHoursCtrl,
                            label: 'Hạn dùng mặc định (giờ, tuỳ chọn)',
                            icon: Icons.schedule_rounded,
                            color: _kMuted,
                            keyboard: TextInputType.number,
                          ),
                        ]);
                      }),
                      const SizedBox(height: 12),

                      // Bộ phận chế biến (Station Code)
                      const Text('Bộ phận chế biến', style: TextStyle(
                        fontSize: 12, color: _kMuted, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _StationChip(
                              label: 'Bếp Nóng',
                              icon: Icons.local_fire_department_rounded,
                              selected: _selectedStationCode == 'bep_nong' || _selectedStationCode == 'nong',
                              onTap: () => setState(() => _selectedStationCode = 'bep_nong'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _StationChip(
                              label: 'Bếp Bar',
                              icon: Icons.local_drink_rounded,
                              selected: _selectedStationCode == 'bep_bar' || _selectedStationCode == 'bar',
                              onTap: () => setState(() => _selectedStationCode = 'bep_bar'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _StationChip(
                              label: 'Thu Ngân',
                              icon: Icons.point_of_sale_rounded,
                              selected: _selectedStationCode == 'thu_ngan',
                              onTap: () => setState(() => _selectedStationCode = 'thu_ngan'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Danh mục chips (chuẩn + tùy chỉnh + nút Thêm)
                      const Text('Danh mục', style: TextStyle(
                        fontSize: 12, color: _kMuted, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        // Chips chuẩn (không có "Khác")
                        ...['Đồ ăn','Đồ uống','Tráng miệng','Combo','Nguyên liệu','Bán thành phẩm'].map((c) {
                          final sel = _catCtrl.text == c;
                          return GestureDetector(
                            onTap: () => setState(() {
                              _catCtrl.text = sel ? '' : c;
                              // Bỏ is_topping nếu chọn danh mục khác
                              if (!sel) _isTopping = false;
                            }),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: sel ? _kNavy : _kNavy.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: sel ? _kNavy : _kBorder)),
                              child: Text(c, style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600,
                                color: sel ? Colors.white : _kMuted)),
                            ),
                          );
                        }),
                        // Chip Topping — màu cam, tự bật is_topping
                        GestureDetector(
                          onTap: () {
                            setState(() {
                              final sel = _isTopping;
                              _isTopping = !sel;
                              if (!sel) {
                                _catCtrl.text = 'Topping';
                                // Load danh sách món chính nếu chưa load
                                if (_allMainProducts.isEmpty) {
                                  _loadMainProductsForTopping();
                                }
                              } else {
                                if (_catCtrl.text == 'Topping') _catCtrl.text = '';
                              }
                            });
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: _isTopping ? _kOrange : _kOrange.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: _isTopping ? _kOrange : _kBorder,
                                width: _isTopping ? 1.5 : 1)),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.add_circle_outline_rounded, size: 14, color: _kOrange),
                              const SizedBox(width: 4),
                              Text('Topping', style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700,
                                color: _isTopping ? Colors.white : _kMuted)),
                            ]),
                          ),
                        ),
                        // Chips tùy chỉnh (có nút xóa)
                        ..._customCats.map((c) {
                          final sel = _catCtrl.text == c;
                          return GestureDetector(
                            onTap: () => setState(() =>
                                _catCtrl.text = sel ? '' : c),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: sel
                                    ? const Color(0xFF7C3AED)
                                    : const Color(0xFF7C3AED).withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: sel
                                      ? const Color(0xFF7C3AED)
                                      : _kBorder)),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                Text(c, style: TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w600,
                                  color: sel ? Colors.white : _kMuted)),
                                const SizedBox(width: 4),
                                GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      _customCats.remove(c);
                                      if (_catCtrl.text == c) _catCtrl.text = '';
                                    });
                                    _persistCustomCategories();
                                  },
                                  child: Icon(Icons.close_rounded,
                                      size: 14,
                                      color: sel
                                          ? Colors.white70
                                          : _kMuted),
                                ),
                              ]),
                            ),
                          );
                        }),
                        // Nút "+ Thêm danh mục"
                        GestureDetector(
                          onTap: _addCustomCategory,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: _kBorder,
                                style: BorderStyle.solid)),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.add_rounded, size: 14, color: _kMuted),
                              const SizedBox(width: 4),
                              Text('Thêm', style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600,
                                color: _kMuted)),
                            ]),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 12),

                      // Đơn vị — tự đổi chips khi là Topping
                      Text(
                        _isTopping ? 'Đơn vị topping' : 'Đơn vị',
                        style: const TextStyle(
                          fontSize: 12, color: _kMuted, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 8,
                        children: (_isTopping ? _toppingUnits : _units).map((u) {
                          // Khi topping: so sánh với _toppingUnit; bình thường: _selectedUnit
                          final sel = _isTopping ? _toppingUnit == u : _selectedUnit == u;
                          return GestureDetector(
                            onTap: () => setState(() {
                              if (_isTopping) {
                                _toppingUnit = u;
                                _selectedUnit = u; // sync cả unit bình thường
                              } else {
                                _selectedUnit = u;
                              }
                            }),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: sel ? _kOrange : _kOrange.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: sel ? _kOrange : _kBorder)),
                              child: Text(u, style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600,
                                color: sel ? Colors.white : _kMuted)),
                            ),
                          );
                        }).toList()),
                      const SizedBox(height: 12),

                      // ── Quy cách pha chế (Dung tích / Khối lượng) ──────────
                      if (!_isTopping) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: _hasConversion ? _kNavy.withValues(alpha: 0.04) : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _hasConversion ? _kNavy.withValues(alpha: 0.3) : _kBorder.withValues(alpha: 0.6)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.scale_rounded, size: 16, color: _hasConversion ? _kNavy : _kMuted),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Quy cách pha chế (Dung tích / Khối lượng)',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: _hasConversion ? _kNavy : Colors.black87,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Dùng khi nguyên liệu bán theo lon/hộp nhưng công thức trừ theo ml/g',
                                          style: TextStyle(fontSize: 11, color: _kMuted),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Switch(
                                    value: _hasConversion,
                                    activeColor: _kOrange,
                                    onChanged: (val) => setState(() => _hasConversion = val),
                                  ),
                                ],
                              ),
                              if (_hasConversion) ...[
                                const Divider(height: 16),
                                Row(
                                  children: [
                                    Text('1 $_selectedUnit =',
                                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kNavy)),
                                    const SizedBox(width: 10),
                                    SizedBox(
                                      width: 90,
                                      child: TextField(
                                        controller: _conversionRateCtrl,
                                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                        decoration: InputDecoration(
                                          isDense: true,
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                          hintText: '385',
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8),
                                      decoration: BoxDecoration(
                                        border: Border.all(color: _kBorder),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: DropdownButton<String>(
                                        value: _conversionUnit,
                                        underline: const SizedBox(),
                                        isDense: true,
                                        items: const [
                                          DropdownMenuItem(value: 'ml', child: Text('ml (mililit)', style: TextStyle(fontSize: 12.5))),
                                          DropdownMenuItem(value: 'g', child: Text('g (gram)', style: TextStyle(fontSize: 12.5))),
                                        ],
                                        onChanged: (v) {
                                          if (v != null) setState(() => _conversionUnit = v);
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),

                      // ── Gắn vào món (chỉ hiện khi là Topping) ──────────────
                      if (_isTopping && _isEdit) ...[ 
                        const Text('🍜 Gắn vào món', style: TextStyle(
                          fontSize: 12, color: _kMuted, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        if (_loadingToppings)
                          const Center(child: Padding(
                            padding: EdgeInsets.all(8),
                            child: CircularProgressIndicator(strokeWidth: 2)))
                        else if (_allMainProducts.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: _kNavy.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: _kBorder)),
                            child: const Text('Chưa có món chính nào trong kho',
                              style: TextStyle(fontSize: 12, color: _kMuted)),
                          )
                        else
                          Wrap(spacing: 8, runSpacing: 8,
                            children: _allMainProducts.map((p) {
                              final pid = p['id'] as String;
                              final sel = _linkedProductIds.contains(pid);
                              return GestureDetector(
                                onTap: () => _toggleProductLink(pid),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 150),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: sel ? _kNavy : _kNavy.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: sel ? _kNavy : _kBorder,
                                      width: sel ? 1.5 : 1)),
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    if (sel) const Icon(Icons.check_rounded,
                                      size: 12, color: Colors.white),
                                    if (sel) const SizedBox(width: 4),
                                    Text(p['name'] as String? ?? '',
                                      style: TextStyle(
                                        fontSize: 12, fontWeight: FontWeight.w600,
                                        color: sel ? Colors.white : _kMuted)),
                                  ]),
                                ),
                              );
                            }).toList()),
                        const SizedBox(height: 8),
                      ],

                      // Hint tab Topping (chỉ hiện khi edit món chính)
                      if (_isEdit && !_isTopping && _tabCtrl != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF3F0FF),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF7C3AED).withValues(alpha: 0.3))),
                          child: Row(children: [
                            Icon(Icons.bubble_chart_rounded, size: 18,
                              color: const Color(0xFF7C3AED)),
                            const SizedBox(width: 8),
                            Expanded(child: Text(
                              '${_linkedToppings.length} topping đang gắn — Nhấn nút Topping trên thẻ để chỉnh',
                              style: TextStyle(
                                fontSize: 12, color: const Color(0xFF7C3AED),
                                fontWeight: FontWeight.w600))),
                          ]),
                        ),
                      ],

                      // Buttons
                      Row(children: [
                        if (_isEdit && widget.onDelete != null) ...[
                          OutlinedButton.icon(
                            onPressed: _saving ? null : _confirmDelete,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _kRed,
                              side: const BorderSide(color: _kRed),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12)),
                            icon: const Icon(Icons.delete_outline_rounded, size: 18),
                            label: const Text('Xoá',
                              style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(child: SizedBox(
                          height: 52,
                          child: ElevatedButton.icon(
                            onPressed: _saving ? null : _save,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _isEdit ? _kNavy : _kGreen,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14))),
                            icon: _saving
                                ? const SizedBox(width: 18, height: 18,
                                    child: CircularProgressIndicator(
                                      color: Colors.white, strokeWidth: 2))
                                : Icon(_isEdit
                                    ? Icons.save_rounded
                                    : Icons.add_circle_rounded),
                            label: Text(
                              _saving
                                  ? 'Đang lưu...'
                                  : (_isEdit ? 'Lưu thay đổi' : 'Thêm sản phẩm'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 15)),
                          ),
                        )),
                      ]),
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
    return mainContent;
  }

  Widget _buildToppingTab() {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Row(children: [
          const Icon(Icons.restaurant_menu_rounded, size: 18, color: _kOrange),
          const SizedBox(width: 8),
          Text('Topping gắn với món này',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _kNavy)),
        ]),
      ),
      if (_loadingToppings)
        const Padding(
          padding: EdgeInsets.all(32),
          child: CircularProgressIndicator(color: _kOrange))
      else if (_allToppings.isEmpty)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.restaurant_menu_rounded, size: 40, color: _kNavy.withValues(alpha: 0.15)),
            const SizedBox(height: 12),
            Text('Chưa có topping nào trong kho',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: _kMuted)),
            const SizedBox(height: 8),
            Text('Vào Kho → Thêm sản phẩm → bật "Là Topping"',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: _kMuted)),
          ]),
        )
      else
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            itemCount: _allToppings.length,
            itemBuilder: (_, i) {
              final t = _allToppings[i];
              final tId = t['id'] as String;
              final isLinked = _linkedToppings.any((lt) => lt['id'] == tId);
              final price = (t['sell_price'] as num?)?.toDouble() ?? 0;
              return GestureDetector(
                onTap: () => _toggleToppingLink(t),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: isLinked ? const Color(0xFFFFF3E0) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isLinked ? _kOrange : _kBorder,
                      width: isLinked ? 1.5 : 1)),
                  child: Row(children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 22, height: 22,
                      decoration: BoxDecoration(
                        color: isLinked ? _kOrange : _kBorder.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(6)),
                      child: isLinked
                          ? const Icon(Icons.check_rounded, color: Colors.white, size: 14)
                          : null),
                    const SizedBox(width: 12),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t['name'] as String? ?? '',
                          style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w700,
                            color: isLinked ? _kOrange : _kNavy)),
                        Text(price > 0 ? '+${price.round()}đ / ${t['topping_unit'] ?? 'phần'}' : 'Miễn phí',
                          style: TextStyle(fontSize: 11, color: _kMuted)),
                      ],
                    )),
                    if (isLinked)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: _kOrange,
                          borderRadius: BorderRadius.circular(8)),
                        child: const Text('Đã gắn',
                          style: TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w700))),
                  ]),
                ),
              );
            },
          ),
        ),
      const SizedBox(height: 16),
    ]);
  }

  Future<void> _addCustomCategory() async {
    final ctrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Thêm danh mục mới',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            hintText: 'Ví dụ: Hải sản, Bia ruợu...',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: _kNavy, width: 2)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: _kNavy),
            child: const Text('Thêm', style: TextStyle(color: Colors.white))),
        ],
      ),
    );
    if (confirmed == true && ctrl.text.trim().isNotEmpty) {
      final newCat = ctrl.text.trim();
      setState(() {
        if (!_customCats.contains(newCat)) _customCats.add(newCat);
        _catCtrl.text = newCat; // auto-select
      });
      _persistCustomCategories();
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    String? imageUrl = _existingImageUrl;

    // Bước 1: Upload ảnh mới nếu có — tách riêng để hiện đúng message khi lỗi
    if (_previewBytes != null) {
      try {
        if (_pickedFile != null) {
          imageUrl = await _imgSvc.uploadFile(_pickedFile!);
        } else {
          // bytes từ AI
          imageUrl = await _imgSvc.uploadBytes(_previewBytes!);
        }
      } catch (e) {
        setState(() { _saving = false; _imageError = 'Upload ảnh lỗi: $e'; });
        return;
      }
    } else if (_existingImageUrl == null && widget.product?.imageUrl != null) {
      // Xóa ảnh cũ khỏi Supabase (silent fail)
      try { await _imgSvc.deleteByUrl(widget.product!.imageUrl!); } catch (_) {}
    }

    // Bước 2: Lưu sản phẩm
    try {
      final price = double.tryParse(_priceCtrl.text.replaceAll(',','')) ?? 0;
      final cost  = double.tryParse(_costCtrl.text.replaceAll(',','')) ?? 0;
      final min   = double.tryParse(_minStockCtrl.text) ?? 0;
      final par   = double.tryParse(_parStockCtrl.text.trim()) ?? 0;
      final shelfHours = int.tryParse(_shelfLifeHoursCtrl.text.trim());
      final selectedCat = _catCtrl.text.trim();
      if (selectedCat.isNotEmpty &&
          !const ['Đồ ăn','Đồ uống','Tráng miệng','Combo','Nguyên liệu','Bán thành phẩm','Topping','Khác'].contains(selectedCat)) {
        if (!_customCats.contains(selectedCat)) {
          _customCats.add(selectedCat);
        }
        await _persistCustomCategories();
      }
      final convRate = _hasConversion ? (double.tryParse(_conversionRateCtrl.text.trim()) ?? 0) : 0.0;
      final convUnit = _hasConversion ? _conversionUnit : '';
      await widget.onSaved(
        _nameCtrl.text.trim(), price, cost,
        selectedCat, _selectedUnit, min,
        imageUrl: imageUrl,
        isTopping: _isTopping,
        toppingUnit: _toppingUnit,
        stationCode: _selectedStationCode,
        conversionRate: convRate,
        conversionUnit: convUnit,
        parStock: par,
        shelfLifeHours: shelfHours);
      if (mounted) setState(() => _saving = false);
    } catch (e) {
      setState(() { _saving = false; _imageError = 'Lỗi lưu: $e'; }); // FIX: message rõ ràng hơn
    }
  }

  void _confirmDelete() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Xoá sản phẩm?',
          style: TextStyle(fontWeight: FontWeight.w800)),
        content: Text(
          '"${widget.product?.name}" sẽ bị ẩn khỏi danh sách. Lịch sử tồn kho vẫn được lưu.',
          style: const TextStyle(color: _kMuted)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx),
            child: const Text('Huỷ')),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await widget.onDelete?.call();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: _kRed, foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10))),
            child: const Text('Xoá'),
          ),
        ],
      ),
    );
  }
}

// Helper widget for station selection chip
class _StationChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _StationChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF1E1C5E)
              : const Color(0xFF1E1C5E).withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? const Color(0xFF1E1C5E) : const Color(0xFFE0D8CC),
            width: 1.5,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                color: selected ? Colors.white : const Color(0xFF9E9085),
                size: 20),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : const Color(0xFF1E1C5E),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Helper field widget
class _PField extends StatelessWidget {
  final TextEditingController ctrl;
  final String label;
  final IconData icon;
  final Color color;
  final String? Function(String?)? validator;
  final TextInputType? keyboard;

  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted  = Color(0xFF9E9085);
  static const _kBg     = Color(0xFFFAF7F2);

  const _PField({
    required this.ctrl, required this.label,
    required this.icon, required this.color,
    this.validator, this.keyboard,
  });

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: ctrl, validator: validator,
    keyboardType: keyboard,
    decoration: InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: _kMuted, fontSize: 13),
      prefixIcon: Icon(icon, color: color, size: 18),
      filled: true, fillColor: _kBg,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kBorder)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kBorder)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: 2)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// PRODUCT IMAGE SECTION — Upload gallery/camera hoặc AI tạo ảnh
// ─────────────────────────────────────────────────────────────────────────────
class _ProductImageSection extends StatelessWidget {
  final Uint8List? previewBytes;
  final String? existingUrl;
  final bool aiLoading;
  final String? error;
  final VoidCallback onPickGallery;
  final VoidCallback onPickCamera;
  final VoidCallback onAiGenerate;
  final VoidCallback onClear;

  const _ProductImageSection({
    required this.previewBytes, required this.existingUrl,
    required this.aiLoading, this.error,
    required this.onPickGallery, required this.onPickCamera,
    required this.onAiGenerate, required this.onClear,
  });

  bool get _hasImage => previewBytes != null || existingUrl != null;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Ảnh sản phẩm', style: TextStyle(
        fontSize: 12, color: _kMuted, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),

      Row(children: [
        // Preview box
        GestureDetector(
          onTap: _hasImage ? null : onPickGallery,
          child: Container(
            width: 90, height: 90,
            decoration: BoxDecoration(
              color: _kBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _kBorder, width: 1.5)),
            clipBehavior: Clip.antiAlias,
            child: _buildPreview(),
          ),
        ),
        const SizedBox(width: 12),

        // Action buttons
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Row 1: Gallery + Camera
            Row(children: [
              Expanded(child: _ImgBtn(
                icon: Icons.photo_library_outlined,
                label: 'Thư viện',
                onTap: onPickGallery,
                color: _kNavy,
              )),
              const SizedBox(width: 8),
              Expanded(child: _ImgBtn(
                icon: Icons.camera_alt_outlined,
                label: 'Camera',
                onTap: onPickCamera,
                color: _kNavy,
              )),
            ]),
            const SizedBox(height: 8),
            // Row 2: Cook.ai Search
            aiLoading
              ? Container(
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF6B35).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0xFFFF6B35).withValues(alpha: 0.3))),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(width: 14, height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2, color: Color(0xFFFF6B35))),
                      SizedBox(width: 8),
                      Text('Đang tìm...',
                        style: TextStyle(fontSize: 11, color: Color(0xFFFF6B35),
                          fontWeight: FontWeight.w600)),
                    ]))
              : _ImgBtn(
                  icon: Icons.image_search_rounded,
                  label: 'Tìm ảnh từ Cook.ai.vn',
                  onTap: onAiGenerate,
                  color: const Color(0xFFFF6B35),
                ),
            if (_hasImage) ...[ 
              const SizedBox(height: 6),
              GestureDetector(
                onTap: onClear,
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.close_rounded, size: 12, color: _kMuted),
                    SizedBox(width: 4),
                    Text('Xoá ảnh', style: TextStyle(
                      fontSize: 11, color: _kMuted)),
                  ]),
              ),
            ],
          ],
        )),
      ]),

      if (error != null) ...[
        const SizedBox(height: 6),
        Row(children: [
          const Icon(Icons.error_outline_rounded, size: 13, color: _kRed),
          const SizedBox(width: 4),
          Expanded(child: Text(error!,
            style: const TextStyle(fontSize: 11, color: _kRed))),
        ]),
      ],
    ]);
  }

  Widget _buildPreview() {
    if (previewBytes != null) {
      return Image.memory(previewBytes!, fit: BoxFit.cover);
    }
    if (existingUrl != null) {
      return Image.network(existingUrl!, fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => const Icon(
          Icons.broken_image_outlined, color: _kMuted));
    }
    return const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(Icons.add_photo_alternate_outlined, size: 28, color: _kMuted),
      SizedBox(height: 4),
      Text('Thêm ảnh', style: TextStyle(fontSize: 10, color: _kMuted)),
    ]);
  }
}

class _ImgBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;
  const _ImgBtn({required this.icon, required this.label,
    required this.onTap, required this.color});

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      height: 36,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25))),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(
          fontSize: 11, color: color, fontWeight: FontWeight.w700)),
      ])),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// TOPPING LINK SHEET — Sheet riêng để cấu hình topping cho từng món chính
// Mở khi bấm nút "🧋 Topping" trên card sản phẩm
// ─────────────────────────────────────────────────────────────────────────────
class _ToppingLinkSheet extends StatefulWidget {
  final StockItem product;
  const _ToppingLinkSheet({required this.product});

  @override
  State<_ToppingLinkSheet> createState() => _ToppingLinkSheetState();
}

class _ToppingLinkSheetState extends State<_ToppingLinkSheet> {
  static const _kNavy   = Color(0xFF1E1C5E);
  static const _kOrange = Color(0xFFE85D20);
  static const _kBg     = Color(0xFFFAF7F2);
  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted  = Color(0xFF9E9085);

  bool _loading = true;
  List<Map<String, dynamic>> _allToppings = [];   // tất cả sản phẩm is_topping=true
  Set<String> _linkedIds = {};                     // topping_id đã link

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final sb = Supabase.instance.client;
      final prefs = await SharedPreferences.getInstance();
      final storeId = prefs.getString('auth_store_id') ?? '';
      if (storeId.isEmpty) return;

      // 1. Tất cả sản phẩm topping của quán
      final allRows = await sb
          .from('products')
          .select('id, name, sell_price, topping_unit, unit')
          .eq('store_id', storeId)
          .eq('is_topping', true)
          .eq('is_deleted', false)
          .order('name');

      // 2. Links hiện tại của sản phẩm này
      final linkRows = await sb
          .from('product_topping_links')
          .select('topping_id')
          .eq('product_id', widget.product.id);

      if (mounted) {
        setState(() {
          _allToppings = List<Map<String, dynamic>>.from(allRows as List);
          _linkedIds = (linkRows as List)
              .map((r) => r['topping_id'] as String)
              .toSet();
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint('[ToppingLinkSheet] _loadData error: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleLink(String toppingId) async {
    final sb = Supabase.instance.client;
    final productId = widget.product.id;
    final isLinked = _linkedIds.contains(toppingId);
    try {
      if (isLinked) {
        await sb.from('product_topping_links').delete()
            .eq('product_id', productId)
            .eq('topping_id', toppingId);
        setState(() => _linkedIds.remove(toppingId));
      } else {
        await sb.from('product_topping_links').upsert(
          {'product_id': productId, 'topping_id': toppingId},
          onConflict: 'product_id,topping_id',
        );
        setState(() => _linkedIds.add(toppingId));
      }
      HapticFeedback.lightImpact();
    } catch (e, st) {
      AppLogger.error('inventory', 'Lỗi liên kết topping: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Liên kết topping thất bại. Hãy chụp lại báo chủ app.'), behavior: SnackBarBehavior.floating));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Header ────────────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [_kNavy, Color(0xFF2D2B8A)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight),
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: Column(children: [
              Center(child: Container(
                width: 40, height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2)),
              )),
              const SizedBox(height: 14),
              Row(children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.restaurant_menu_rounded, size: 18, color: _kOrange),
                ),
                const SizedBox(width: 12),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Cấu hình Topping',
                      style: TextStyle(
                        color: Colors.white, fontSize: 17,
                        fontWeight: FontWeight.w800)),
                    Text(widget.product.name,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                )),
                // Badge số topping đã chọn
                if (_linkedIds.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: _kOrange,
                      borderRadius: BorderRadius.circular(20)),
                    child: Text('${_linkedIds.length} đã chọn',
                      style: const TextStyle(
                        color: Colors.white, fontSize: 12,
                        fontWeight: FontWeight.w700)),
                  ),
              ]),
            ]),
          ),

          // ── Content ───────────────────────────────────────────────────
          Flexible(
            child: _loading
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(40),
                    child: CircularProgressIndicator(color: _kOrange)))
              : _allToppings.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(40),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.restaurant_menu_rounded, size: 48, color: _kNavy.withValues(alpha: 0.12)),
                        const SizedBox(height: 12),
                        const Text('Chưa có sản phẩm topping nào',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
                            color: Color(0xFF1E1C5E))),
                        const SizedBox(height: 6),
                        Text('Vào Kho → Thêm SP → bật chip "Topping"',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: _kMuted)),
                      ]),
                    ))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                    itemCount: _allToppings.length,
                    itemBuilder: (_, i) {
                      final t = _allToppings[i];
                      final tId = t['id'] as String;
                      final isLinked = _linkedIds.contains(tId);
                      final price = (t['sell_price'] as num?)?.toDouble() ?? 0;
                      final unit = t['topping_unit'] as String? ??
                          t['unit'] as String? ?? 'phần';

                      return GestureDetector(
                        onTap: () => _toggleLink(tId),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: isLinked
                                ? const Color(0xFFFFF3E0)
                                : _kBg,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isLinked ? _kOrange : _kBorder,
                              width: isLinked ? 1.5 : 1)),
                          child: Row(children: [
                            // Checkbox
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 24, height: 24,
                              decoration: BoxDecoration(
                                color: isLinked ? _kOrange : Colors.white,
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(
                                  color: isLinked ? _kOrange : _kBorder,
                                  width: 1.5)),
                              child: isLinked
                                ? const Icon(Icons.check_rounded,
                                    color: Colors.white, size: 16)
                                : null),
                            const SizedBox(width: 12),
                            // Info
                            Expanded(child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(t['name'] as String? ?? '',
                                  style: TextStyle(
                                    fontSize: 14, fontWeight: FontWeight.w700,
                                    color: isLinked ? _kOrange : _kNavy)),
                                const SizedBox(height: 2),
                                Text(
                                  price > 0
                                    ? '+${fmtVnd(price)} / $unit'
                                    : 'Miễn phí / $unit',
                                  style: TextStyle(
                                    fontSize: 12, color: _kMuted)),
                              ])),
                            // Badge
                            if (isLinked)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: _kOrange,
                                  borderRadius: BorderRadius.circular(8)),
                                child: const Text('Đã gắn',
                                  style: TextStyle(
                                    fontSize: 11, color: Colors.white,
                                    fontWeight: FontWeight.w700))),
                          ]),
                        ),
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
// COOK.AI IMAGE PICKER SHEET
// Hiển thị grid ảnh từ Cook.ai library để chọn
// ─────────────────────────────────────────────────────────────────────────────
class _CookAiPickerSheet extends StatelessWidget {
  final List<dynamic> recipes;
  const _CookAiPickerSheet({required this.recipes});

  String _imageUrl(dynamic r) {
    final img = (r['image'] ?? '') as String;
    if (img.startsWith('http')) return img;
    return 'https://cook.ai.vn$img';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFFFF6B35), Color(0xFFFF8C42)],
                begin: Alignment.topLeft, end: Alignment.bottomRight),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(children: [
              Center(child: Container(
                width: 36, height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2)),
              )),
              const SizedBox(height: 12),
              const Row(children: [
                Text('🍜', style: TextStyle(fontSize: 20)),
                SizedBox(width: 8),
                Text('Chọn ảnh từ Cook.ai',
                  style: TextStyle(color: Colors.white,
                    fontSize: 16, fontWeight: FontWeight.w800)),
              ]),
              const SizedBox(height: 2),
              Text('${recipes.length} kết quả phù hợp',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7),
                  fontSize: 12)),
            ]),
          ),

          // Grid
          Flexible(
            child: GridView.builder(
              padding: const EdgeInsets.all(16),
              shrinkWrap: true,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 0.85,
              ),
              itemCount: recipes.length,
              itemBuilder: (ctx, i) {
                final r = recipes[i];
                final imgUrl = _imageUrl(r);
                final name = (r['name'] ?? '') as String;
                return GestureDetector(
                  onTap: () => Navigator.pop(ctx, {'imageUrl': imgUrl, 'name': name}),
                  child: Column(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.network(
                            imgUrl,
                            fit: BoxFit.cover,
                            width: double.infinity,
                            errorBuilder: (_, __, ___) => Container(
                              color: const Color(0xFFF5F5F5),
                              child: const Icon(Icons.broken_image_outlined,
                                color: Color(0xFFBBBBBB))),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 10, fontWeight: FontWeight.w600,
                          color: Color(0xFF333333)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          SizedBox(height: MediaQuery.of(context).padding.bottom + 8),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TOPPING GROUP TAB — Quản lý Nhóm Topping (Phương án B)
// ─────────────────────────────────────────────────────────────────────────────
// Provider để load tất cả groups
final _allToppingGroupsProvider = FutureProvider.autoDispose<List<ToppingGroupModel>>((ref) async {
  return ToppingGroupRepository().fetchAll();
});

class _ToppingGroupTab extends ConsumerStatefulWidget {
  const _ToppingGroupTab();

  @override
  ConsumerState<_ToppingGroupTab> createState() => _ToppingGroupTabState();
}

class _ToppingGroupTabState extends ConsumerState<_ToppingGroupTab> {
  static const _kNavy   = Color(0xFF1E1C5E);
  static const _kNavyL  = Color(0xFF2D2B8A);
  static const _kOrange = Color(0xFFE85D20);
  static const _kBg     = Color(0xFFFAF7F2);
  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted  = Color(0xFF9E9085);

  @override
  Widget build(BuildContext context) {
    final groupsAsync = ref.watch(_allToppingGroupsProvider);
    return Scaffold(
      backgroundColor: _kBg,
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'topping_group_fab',
        backgroundColor: _kOrange,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Tạo nhóm', style: TextStyle(fontWeight: FontWeight.w700)),
        onPressed: () => _openEditGroupSheet(context, null),
      ),
      body: groupsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, st) {
          AppLogger.error('inventory', 'Tải nhóm topping thất bại: $e', e, st);
          return const Center(child: Text('Tải nhóm topping thất bại. Hãy chụp lại báo chủ app.'));
        },
        data: (groups) {
          if (groups.isEmpty) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.restaurant_menu_rounded, size: 56, color: _kNavy.withValues(alpha: 0.12)),
                const SizedBox(height: 16),
                Text('Chưa có nhóm topping nào',
                  style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w700, color: _kNavy)),
                const SizedBox(height: 8),
                Text('Tạo nhóm để gắn vào nhiều món cùng lúc',
                  style: GoogleFonts.plusJakartaSans(fontSize: 13, color: _kMuted)),
                const SizedBox(height: 24),
                ElevatedButton.icon(
                  onPressed: () => _openEditGroupSheet(context, null),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kOrange, foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12)),
                  icon: const Icon(Icons.add_rounded),
                  label: Text('Tạo nhóm đầu tiên',
                    style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700)),
                ),
              ]),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            itemCount: groups.length,
            itemBuilder: (_, i) {
              final g = groups[i];
              return _ToppingGroupCard(
                group: g,
                onEdit: () => _openEditGroupSheet(context, g),
              );
            },
          );
        },
      ),
    );
  }

  void _openEditGroupSheet(BuildContext context, ToppingGroupModel? group) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EditToppingGroupSheet(
        group: group,
        onSaved: () => ref.invalidate(_allToppingGroupsProvider),
      ),
    );
  }
}

// ── Group Card ────────────────────────────────────────────────────────────────
class _ToppingGroupCard extends StatelessWidget {
  final ToppingGroupModel group;
  final VoidCallback onEdit;

  static const _kNavy   = Color(0xFF1E1C5E);
  static const _kOrange = Color(0xFFE85D20);
  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted  = Color(0xFF9E9085);

  const _ToppingGroupCard({required this.group, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onEdit,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _kBorder),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 2))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _kOrange.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.restaurant_menu_rounded, size: 16, color: _kOrange),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(group.name, style: GoogleFonts.plusJakartaSans(
                fontSize: 15, fontWeight: FontWeight.w800, color: _kNavy)),
              if (group.description?.isNotEmpty == true)
                Text(group.description!, style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kMuted)),
            ])),
            Icon(Icons.chevron_right_rounded, color: _kMuted),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 6, children: [
            _InfoChip(
              icon: Icons.bubble_chart_rounded,
              label: '${group.items.length} topping',
              color: _kNavy,
            ),
            _InfoChip(
              icon: Icons.tune_rounded,
              label: group.minSelect == 0
                  ? 'Tùy chọn'
                  : 'Min ${group.minSelect}',
              color: group.minSelect > 0 ? _kOrange : _kMuted,
            ),
            if (group.maxSelect < 10)
              _InfoChip(
                icon: Icons.numbers_rounded,
                label: 'Max ${group.maxSelect}',
                color: _kNavy,
              ),
          ]),
          if (group.items.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 4,
              children: group.items.take(5).map((item) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _kOrange.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _kOrange.withValues(alpha: 0.3))),
                child: Text(
                  item.sellPrice > 0
                      ? '${item.productName} +${(item.sellPrice / 1000).toStringAsFixed(0)}k'
                                    : item.productName,
                                style: GoogleFonts.plusJakartaSans(fontSize: 11, color: _kOrange, fontWeight: FontWeight.w600)),
              )).toList()
              ..addAll(group.items.length > 5 ? [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _kBorder, borderRadius: BorderRadius.circular(20)),
                  child: Text('+${group.items.length - 5} nữa',
                    style: GoogleFonts.plusJakartaSans(fontSize: 11, color: _kMuted)),
                )
              ] : []),
            ),
          ],
        ]),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  const _InfoChip({required this.icon, required this.label, required this.color});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
    Icon(icon, size: 12, color: color),
    const SizedBox(width: 4),
    Text(label, style: GoogleFonts.plusJakartaSans(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
  ]);
}

// ── Edit Topping Group Sheet ───────────────────────────────────────────────
class _EditToppingGroupSheet extends ConsumerStatefulWidget {
  final ToppingGroupModel? group;
  final VoidCallback onSaved;
  const _EditToppingGroupSheet({this.group, required this.onSaved});
  @override
  ConsumerState<_EditToppingGroupSheet> createState() => _EditToppingGroupSheetState();
}

class _EditToppingGroupSheetState extends ConsumerState<_EditToppingGroupSheet>
    with SingleTickerProviderStateMixin {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  int _minSelect = 0;
  int _maxSelect = 10;
  bool _saving = false;
  TabController? _innerTab;

  // Topping products available in kho
  List<Map<String, dynamic>> _allToppingProducts = [];
  // Items currently in this group (productId set)
  Set<String> _selectedItemIds = {};
  // Products linked to this group
  List<Map<String, dynamic>> _allMenuProducts = [];
  Set<String> _linkedProductIds = {};
  bool _loadingData = false;

  static const _kNavy   = Color(0xFF1E1C5E);
  static const _kNavyL  = Color(0xFF2D2B8A);
  static const _kOrange = Color(0xFFE85D20);
  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted  = Color(0xFF9E9085);
  static const _kBg     = Color(0xFFFAF7F2);
  static const _kGreen  = Color(0xFF2E7D32);
  static const _kRed    = Color(0xFFC62828);

  bool get _isEdit => widget.group != null;

  @override
  void initState() {
    super.initState();
    _innerTab = TabController(length: 2, vsync: this);
    final g = widget.group;
    if (g != null) {
      _nameCtrl.text = g.name;
      _descCtrl.text = g.description ?? '';
      _minSelect = g.minSelect;
      _maxSelect = g.maxSelect;
      _selectedItemIds = g.items.map((i) => i.productId).toSet();
    }
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _loadingData = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final storeId = prefs.getString('auth_store_id') ?? '';
      if (storeId.isEmpty) return;
      // Load all topping products
      final tRows = await Supabase.instance.client
          .from('products')
          .select('id, name, sell_price, unit, topping_unit')
          .eq('store_id', storeId)
          .eq('is_topping', true)
          .eq('is_deleted', false)
          .order('name');
      _allToppingProducts = List<Map<String, dynamic>>.from(tRows as List);
      // Load all menu products (non-topping)
      final mRows = await Supabase.instance.client
          .from('products')
          .select('id, name, category')
          .eq('store_id', storeId)
          .eq('is_topping', false)
          .eq('is_deleted', false)
          .order('name');
      _allMenuProducts = List<Map<String, dynamic>>.from(mRows as List);
      // Load linked products if editing
      if (_isEdit && widget.group != null) {
        final linkedIds = await ToppingGroupRepository().fetchLinkedProductIds(widget.group!.id);
        _linkedProductIds = linkedIds.toSet();
      }
    } catch (e) {
      debugPrint('[EditToppingGroupSheet] _loadData error: $e');
    } finally {
      if (mounted) setState(() => _loadingData = false);
    }
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      final repo = ToppingGroupRepository();
      String groupId;
      if (_isEdit) {
        groupId = widget.group!.id;
        await repo.updateGroup(groupId,
          name: _nameCtrl.text.trim(),
          description: _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
          minSelect: _minSelect,
          maxSelect: _maxSelect,
        );
      } else {
        final id = await repo.createGroup(
          name: _nameCtrl.text.trim(),
          description: _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
          minSelect: _minSelect,
          maxSelect: _maxSelect,
        );
        if (id == null) throw Exception('Tạo nhóm thất bại');
        groupId = id;
      }
      // Sync items
      await repo.syncGroupItems(groupId, _selectedItemIds.toList());
      // Sync linked products
      await repo.syncGroupProducts(groupId, _linkedProductIds.toList());
      widget.onSaved();
      if (mounted) Navigator.pop(context);
    } catch (e, st) {
      AppLogger.error('inventory', 'Lỗi đồng bộ nhóm topping: $e', e, st);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Lưu nhóm thất bại. Hãy chụp lại báo chủ app.'), backgroundColor: _kRed));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Xóa nhóm topping?', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Text('Nhóm "${widget.group?.name}" sẽ bị xóa và tách khỏi tất cả sản phẩm.',
          style: const TextStyle(color: _kMuted)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: _kRed),
            child: const Text('Xóa', style: TextStyle(color: Colors.white))),
        ],
      ),
    );
    if (confirmed == true) {
      await ToppingGroupRepository().deleteGroup(widget.group!.id);
      widget.onSaved();
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose(); _descCtrl.dispose(); _innerTab?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.85,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        child: Column(children: [
          // ── Handle ──
          const SizedBox(height: 10),
          Center(child: Container(width: 40, height: 4,
            decoration: BoxDecoration(color: _kBorder, borderRadius: BorderRadius.circular(2)))),
          // ── Header ──
          Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [Color(0xFF1E1C5E), Color(0xFF2D2B8A)]),
              borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
            child: Column(children: [
              Row(children: [
                Container(padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.restaurant_menu_rounded, size: 18, color: _kOrange)),
                const SizedBox(width: 12),
                Expanded(child: Text(
                  _isEdit ? 'Sửa nhóm topping' : 'Tạo nhóm topping mới',
                  style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white))),
                IconButton(
                  tooltip: 'Đóng',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, color: Colors.white54)),
              ]),
              const SizedBox(height: 10),
              TabBar(
                controller: _innerTab,
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white54,
                indicatorColor: _kOrange,
                indicatorWeight: 3,
                labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                tabs: const [
                  Tab(text: '⚙️  Cấu hình'),
                  Tab(text: '🍜  Áp dụng cho món'),
                ],
              ),
            ]),
          ),
          // ── Content ──
          Expanded(
            child: TabBarView(controller: _innerTab, children: [
              // ─ Tab 0: Cấu hình ─
              _loadingData
                ? const Center(child: CircularProgressIndicator())
                : SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    // Tên nhóm
                    TextField(
                      controller: _nameCtrl,
                      decoration: InputDecoration(
                        labelText: 'Tên nhóm *',
                        hintText: 'VD: Topping Trà Sữa, Size Ly, Mức Đường Đá',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: _kNavy, width: 2)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _descCtrl,
                      decoration: InputDecoration(
                        labelText: 'Mô tả (tuỳ chọn)',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: _kNavy, width: 2)),
                      ),
                    ),
                    const SizedBox(height: 20),
                    // Min/Max select
                    Row(children: [
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Chọn tối thiểu', style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kMuted, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        Row(children: [
                          GestureDetector(
                            onTap: () => setState(() { if (_minSelect > 0) _minSelect--; }),
                            child: Container(width: 34, height: 34,
                              decoration: BoxDecoration(color: _kNavy.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
                              child: const Icon(Icons.remove_rounded, size: 16, color: _kNavy))),
                          SizedBox(width: 40, child: Text('$_minSelect',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(fontSize: 18, fontWeight: FontWeight.w800, color: _kNavy))),
                          GestureDetector(
                            onTap: () => setState(() { if (_minSelect < _maxSelect) _minSelect++; }),
                            child: Container(width: 34, height: 34,
                              decoration: BoxDecoration(color: _kNavy, borderRadius: BorderRadius.circular(8)),
                              child: const Icon(Icons.add_rounded, size: 16, color: Colors.white))),
                        ]),
                      ])),
                      const SizedBox(width: 20),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Chọn tối đa', style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kMuted, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        Row(children: [
                          GestureDetector(
                            onTap: () => setState(() { if (_maxSelect > _minSelect && _maxSelect > 1) _maxSelect--; }),
                            child: Container(width: 34, height: 34,
                              decoration: BoxDecoration(color: _kNavy.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
                              child: const Icon(Icons.remove_rounded, size: 16, color: _kNavy))),
                          SizedBox(width: 40, child: Text(_maxSelect >= 10 ? '∞' : '$_maxSelect',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(fontSize: 18, fontWeight: FontWeight.w800, color: _kNavy))),
                          GestureDetector(
                            onTap: () => setState(() { if (_maxSelect < 20) _maxSelect++; }),
                            child: Container(width: 34, height: 34,
                              decoration: BoxDecoration(color: _kNavy, borderRadius: BorderRadius.circular(8)),
                              child: const Icon(Icons.add_rounded, size: 16, color: Colors.white))),
                        ]),
                      ])),
                    ]),
                    const SizedBox(height: 20),
                    // Topping items trong nhóm
                    Row(children: [
                      Text('Topping trong nhóm',
                        style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w700, color: _kNavy)),
                      const Spacer(),
                      Text('${_selectedItemIds.length} đã chọn',
                        style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kMuted)),
                    ]),
                    const SizedBox(height: 10),
                    if (_allToppingProducts.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: _kBorder.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(12)),
                        child: Row(children: [
                          const Text('⚠️', style: TextStyle(fontSize: 16)),
                          const SizedBox(width: 10),
                          Expanded(child: Text(
                            'Chưa có topping nào trong kho.\nVào tab "Hàng hoá" → bật "Là Topping".',
                            style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kMuted))),
                        ]),
                      )
                    else
                      ...(_allToppingProducts.map((t) {
                        final tId = t['id'] as String;
                        final isSelected = _selectedItemIds.contains(tId);
                        final price = (t['sell_price'] as num?)?.toDouble() ?? 0;
                        final unit = t['topping_unit'] as String? ?? t['unit'] as String? ?? 'phần';
                        return GestureDetector(
                          onTap: () => setState(() {
                            if (isSelected) _selectedItemIds.remove(tId);
                            else _selectedItemIds.add(tId);
                          }),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: isSelected ? _kOrange.withValues(alpha: 0.07) : _kBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected ? _kOrange : _kBorder,
                                width: isSelected ? 1.5 : 1)),
                            child: Row(children: [
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                width: 22, height: 22,
                                decoration: BoxDecoration(
                                  color: isSelected ? _kOrange : _kBorder.withValues(alpha: 0.3),
                                  borderRadius: BorderRadius.circular(6)),
                                child: isSelected
                                    ? const Icon(Icons.check_rounded, color: Colors.white, size: 14)
                                    : null),
                              const SizedBox(width: 12),
                              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(t['name'] as String? ?? '',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13, fontWeight: FontWeight.w700,
                                    color: isSelected ? _kOrange : _kNavy)),
                                if (price > 0)
                                  Text(
                                                        '+${(price / 1000).toStringAsFixed(0)}k/$unit',
                                                        style: GoogleFonts
                                                            .plusJakartaSans(fontSize: 11, color: _kMuted)),
                              ])),
                            ]),
                          ),
                        );
                      })),
                    const SizedBox(height: 80),
                  ]),
                ),
              // ─ Tab 1: Áp dụng cho món ─
              _loadingData
                ? const Center(child: CircularProgressIndicator())
                : Column(children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF3F0FF),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _kNavy.withValues(alpha: 0.15))),
                        child: Row(children: [
                          Icon(Icons.info_outline_rounded, size: 16, color: _kNavyL),
                          const SizedBox(width: 8),
                          Expanded(child: Text(
                            'Tick các món sẽ hiện nhóm topping này khi gọi món',
                            style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kNavyL))),
                        ]),
                      ),
                    ),
                    Expanded(
                      child: _allMenuProducts.isEmpty
                        ? Center(child: Text('Chưa có sản phẩm nào',
                            style: GoogleFonts.plusJakartaSans(color: _kMuted)))
                        : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: _allMenuProducts.length,
                          itemBuilder: (_, i) {
                            final p = _allMenuProducts[i];
                            final pId = p['id'] as String;
                            final isLinked = _linkedProductIds.contains(pId);
                            return GestureDetector(
                              onTap: () => setState(() {
                                HapticFeedback.lightImpact();
                                if (isLinked) _linkedProductIds.remove(pId);
                                else _linkedProductIds.add(pId);
                              }),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: isLinked ? _kNavy.withValues(alpha: 0.05) : Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isLinked ? _kNavy : _kBorder,
                                    width: isLinked ? 1.5 : 1)),
                                child: Row(children: [
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 150),
                                    width: 22, height: 22,
                                    decoration: BoxDecoration(
                                      color: isLinked ? _kNavy : _kBorder.withValues(alpha: 0.3),
                                      borderRadius: BorderRadius.circular(6)),
                                    child: isLinked
                                        ? const Icon(Icons.check_rounded, color: Colors.white, size: 14)
                                        : null),
                                  const SizedBox(width: 12),
                                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(p['name'] as String? ?? '',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 13, fontWeight: FontWeight.w700,
                                        color: isLinked ? _kNavy : _kNavy)),
                                    if ((p['category'] as String?)?.isNotEmpty == true)
                                      Text(p['category'] as String,
                                        style: GoogleFonts.plusJakartaSans(fontSize: 11, color: _kMuted)),
                                  ])),
                                  if (isLinked)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: _kNavy, borderRadius: BorderRadius.circular(8)),
                                      child: Text('Đã gắn',
                                        style: GoogleFonts.plusJakartaSans(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w700))),
                                ]),
                              ),
                            );
                          },
                        ),
                    ),
                  ]),
            ]),
          ),
          // ── Bottom Buttons ──
          Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: _kBorder))),
            child: Row(children: [
              if (_isEdit) ...[
                OutlinedButton.icon(
                  onPressed: _saving ? null : _delete,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _kRed, side: BorderSide(color: _kRed),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Xóa', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(child: SizedBox(
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: _saving ? null : _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _isEdit ? _kNavy : _kGreen,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  icon: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : Icon(_isEdit ? Icons.save_rounded : Icons.add_circle_rounded),
                  label: Text(
                    _saving ? 'Đang lưu...' : (_isEdit ? 'Lưu thay đổi' : 'Tạo nhóm'),
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
              )),
            ]),
          ),
        ]),
      ),
    );
  }
}
