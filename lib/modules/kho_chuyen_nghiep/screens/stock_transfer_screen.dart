import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../../core/repositories/chain_repository.dart';
import '../../../core/services/store_auth_service.dart';
import '../../../core/theme/kho_theme.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../../core/utils/string_utils.dart';
import '../../kho/providers/kho_providers.dart';
import '../../kho/repository/kho_repository.dart';
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';

// ─────────────────────────────────────────────────────────────────────────────
// CHUYỂN KHO NỘI BỘ GIỮA CÁC CHI NHÁNH (Chủ quán ≥ 2 cửa hàng)
// ─────────────────────────────────────────────────────────────────────────────

class StockTransferScreen extends ConsumerStatefulWidget {
  const StockTransferScreen({super.key});

  @override
  ConsumerState<StockTransferScreen> createState() =>
      _StockTransferScreenState();
}

class _StockTransferScreenState extends ConsumerState<StockTransferScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;

  bool _loadingStores = true;
  String? _storeError;
  String _currentStoreId = '';
  List<OwnedStore> _otherStores = const [];
  OwnedStore? _targetStore;

  final List<_TransferLine> _lines = [];
  final _noteCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _loadOwnedStores();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _noteCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _loadOwnedStores() async {
    setState(() {
      _loadingStores = true;
      _storeError = null;
    });
    try {
      final info = await StoreAuthService.getStoreInfo();
      _currentStoreId = info['store_id'] ?? '';
      final mine = await ChainRepository().listMine();
      final others = mine.ownedStores
          .where((s) => s.storeId != _currentStoreId)
          .toList();
      if (!mounted) return;
      setState(() {
        _otherStores = others;
        if (others.isNotEmpty && _targetStore == null) {
          _targetStore = others.first;
        }
        _loadingStores = false;
      });
    } on ChainException catch (e) {
      if (!mounted) return;
      setState(() {
        _storeError = e.code == 'OWNER_ONLY'
            ? 'Chỉ Chủ quán mới có quyền chuyển kho giữa các chi nhánh.'
            : e.message;
        _loadingStores = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _storeError = 'Không tải được danh sách chi nhánh: $e';
        _loadingStores = false;
      });
    }
  }

  Future<void> _pickIngredient(List<StockItem> items) async {
    final added = _lines.map((l) => l.item.id).toSet();
    final available = items
        .where((i) =>
            i.isActive &&
            (i.productType == 'ingredient' ||
                i.productType == 'semi_finished') &&
            !added.contains(i.id))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    final picked = await showModalBottomSheet<StockItem>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        String q = '';
        return StatefulBuilder(
          builder: (ctx, setM) {
            final filtered = available
                .where((i) => q.isEmpty || i.name.containsSearch(q))
                .toList();
            return Container(
              height: MediaQuery.of(ctx).size.height * 0.72,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: KhoTheme.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: TextField(
                      autofocus: true,
                      onChanged: (v) => setM(() => q = v),
                      decoration: KhoTheme.inputDecoration(
                        hint: 'Tìm nguyên liệu / bán thành phẩm...',
                      ).copyWith(
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      ),
                    ),
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              'Không còn nguyên liệu phù hợp',
                              style: GoogleFonts.plusJakartaSans(
                                color: KhoTheme.muted,
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final item = filtered[idx];
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: (item.productType == 'semi_finished'
                                            ? KhoTheme.violet
                                            : KhoTheme.navy)
                                        .withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Icon(
                                    item.productType == 'semi_finished'
                                        ? Icons.soup_kitchen_rounded
                                        : Icons.egg_alt_rounded,
                                    size: 18,
                                    color: item.productType == 'semi_finished'
                                        ? KhoTheme.violet
                                        : KhoTheme.navy,
                                  ),
                                ),
                                title: Text(
                                  item.name,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: KhoTheme.ink,
                                  ),
                                ),
                                subtitle: Text(
                                  'Tồn hiện tại: ${fmtStock(item.stockQty, item.unit, conversionRate: item.conversionRate, conversionUnit: item.conversionUnit)}',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 11.5,
                                    color: item.stockQty <= 0
                                        ? KhoTheme.red
                                        : KhoTheme.muted,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.add_circle_outline_rounded,
                                  color: KhoTheme.violet,
                                ),
                                onTap: () => Navigator.pop(ctx, item),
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

    if (picked != null && mounted) {
      setState(() {
        _lines.add(_TransferLine(item: picked));
      });
    }
  }

  Future<void> _submit() async {
    if (_targetStore == null) {
      _toast('Vui lòng chọn chi nhánh nhận hàng', error: true);
      return;
    }
    if (_lines.isEmpty) {
      _toast('Thêm ít nhất 1 nguyên liệu để chuyển', error: true);
      return;
    }
    final invalid = _lines.where((l) => l.qty <= 0).toList();
    if (invalid.isNotEmpty) {
      _toast('Số lượng chuyển phải lớn hơn 0', error: true);
      return;
    }

    final overStock =
        _lines.where((l) => l.qty > l.item.stockQty).toList();
    if (overStock.isNotEmpty) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('Số lượng vượt tồn hiện tại'),
          content: Text(
            'Có ${overStock.length} mặt hàng vượt tồn kho hiện có (${overStock.map((e) => e.item.name).take(3).join(', ')}). Tồn kho chi nhánh xuất sẽ âm. Tiếp tục?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Kiểm tra lại'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: KhoTheme.amber,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Vẫn chuyển'),
            ),
          ],
        ),
      );
      if (proceed != true) return;
    }

    setState(() => _submitting = true);
    HapticFeedback.mediumImpact();
    try {
      final res = await ref.read(khoProRepositoryProvider).transferStockToStore(
            toStoreId: _targetStore!.storeId,
            items: _lines
                .map((l) => (productId: l.item.id, quantity: l.qty))
                .toList(),
            note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
          );

      ref.invalidate(allStockProvider);
      ref.invalidate(stockTransfersProvider);
      ref.invalidate(reorderSuggestionsProvider);

      if (!mounted) return;
      setState(() {
        for (final l in _lines) {
          l.dispose();
        }
        _lines.clear();
        _noteCtrl.clear();
        _submitting = false;
      });
      _toast(
        'Đã chuyển ${res.itemCount} mặt hàng (${res.transferNumber}) sang ${_targetStore!.name}',
      );
      _tabCtrl.animateTo(1);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      _toast('Chuyển kho thất bại: $e', error: true);
    }
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
        ),
        backgroundColor: error ? KhoTheme.red : KhoTheme.green,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stockAsync = ref.watch(allStockProvider);
    final historyAsync = ref.watch(stockTransfersProvider);

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      appBar: AppBar(
        backgroundColor: KhoTheme.navy,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          'Chuyển kho giữa chi nhánh',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        bottom: TabBar(
          controller: _tabCtrl,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white54,
          indicatorColor: const Color(0xFFE85D20),
          indicatorWeight: 3,
          tabs: const [
            Tab(text: 'Tạo phiếu chuyển'),
            Tab(text: 'Lịch sử chuyển'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _buildCreateTab(stockAsync),
          _buildHistoryTab(historyAsync),
        ],
      ),
    );
  }

  Widget _buildCreateTab(AsyncValue<List<StockItem>> stockAsync) {
    if (_loadingStores) {
      return const Center(
        child: CircularProgressIndicator(color: KhoTheme.violet),
      );
    }
    if (_storeError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline_rounded,
                  size: 48, color: KhoTheme.amber),
              const SizedBox(height: 12),
              Text(
                _storeError!,
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: KhoTheme.ink,
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _loadOwnedStores,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      );
    }
    if (_otherStores.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.store_mall_directory_rounded,
                  size: 52, color: KhoTheme.muted),
              const SizedBox(height: 12),
              Text(
                'Chưa có chi nhánh khác để chuyển kho',
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: KhoTheme.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Tính năng chuyển kho nội bộ dùng cho Chủ quán sở hữu từ 2 chi nhánh trở lên.',
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.5,
                  color: KhoTheme.muted,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // ── Chọn chi nhánh nhận ─────────────────────────────────
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: KhoTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const Icon(Icons.swap_horiz_rounded,
                          size: 18, color: KhoTheme.violet),
                      const SizedBox(width: 6),
                      Text(
                        'Chi nhánh nhận hàng',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: KhoTheme.navy,
                        ),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _otherStores.map((s) {
                        final sel = _targetStore?.storeId == s.storeId;
                        return ChoiceChip(
                          label: Text(
                            s.storeCode.isNotEmpty
                                ? '${s.name} (${s.storeCode})'
                                : s.name,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: sel ? Colors.white : KhoTheme.navy,
                            ),
                          ),
                          selected: sel,
                          selectedColor: KhoTheme.navy,
                          backgroundColor:
                              KhoTheme.navy.withValues(alpha: 0.06),
                          onSelected: (_) => setState(() => _targetStore = s),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // ── Danh sách mặt hàng chuyển ───────────────────────────
              Row(
                children: [
                  const Icon(Icons.inventory_2_rounded,
                      size: 16, color: KhoTheme.violet),
                  const SizedBox(width: 6),
                  Text(
                    'Nguyên liệu / Bán thành phẩm (${_lines.length})',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: KhoTheme.navy,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ..._lines.asMap().entries.map((e) {
                final idx = e.key;
                final line = e.value;
                final over = line.qty > line.item.stockQty;
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: over
                          ? KhoTheme.amber.withValues(alpha: 0.6)
                          : KhoTheme.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              line.item.name,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: KhoTheme.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Tồn nguồn: ${fmtQty(line.item.stockQty)} ${line.item.unit}',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11.5,
                                color: over ? KhoTheme.amber : KhoTheme.muted,
                                fontWeight:
                                    over ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 92,
                        child: TextField(
                          controller: line.qtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          textAlign: TextAlign.center,
                          onChanged: (_) => setState(() {}),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: KhoTheme.navy,
                          ),
                          decoration: KhoTheme.inputDecoration(hint: '0')
                              .copyWith(
                            suffixText: line.item.unit,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        icon: const Icon(Icons.close_rounded,
                            size: 18, color: KhoTheme.red),
                        onPressed: () {
                          setState(() {
                            _lines.removeAt(idx).dispose();
                          });
                        },
                      ),
                    ],
                  ),
                );
              }),

              stockAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Text('Lỗi tải kho: $e'),
                data: (items) => OutlinedButton.icon(
                  onPressed: () => _pickIngredient(items),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: KhoTheme.violet,
                    side: const BorderSide(color: KhoTheme.violet, width: 1.5),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.add_circle_rounded),
                  label: Text(
                    'Thêm nguyên liệu chuyển',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 14),
              TextField(
                controller: _noteCtrl,
                maxLines: 2,
                decoration: KhoTheme.inputDecoration(
                  hint: 'Ghi chú phiếu chuyển (ví dụ: Bổ sung ca tối)...',
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            MediaQuery.of(context).padding.bottom + 12,
          ),
          decoration: BoxDecoration(
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.06),
                blurRadius: 14,
                offset: const Offset(0, -3),
              ),
            ],
          ),
          child: SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              onPressed: _submitting || _lines.isEmpty ? null : _submit,
              style: ElevatedButton.styleFrom(
                backgroundColor: KhoTheme.navy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: _submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.local_shipping_rounded),
              label: Text(
                _submitting
                    ? 'Đang chuyển kho...'
                    : 'Xác nhận chuyển ${_lines.length} mặt hàng',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryTab(AsyncValue<List<StockTransferRecord>> historyAsync) {
    final fmtDate = DateFormat('dd/MM/yyyy HH:mm');
    final canViewCost = ref.watch(khoProPermsProvider).canViewCost;
    final storeNameMap = {
      for (final s in _otherStores) s.storeId: s.name,
    };
    return historyAsync.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: KhoTheme.violet),
      ),
      error: (e, _) => Center(child: Text('Lỗi: $e')),
      data: (records) {
        if (records.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.local_shipping_outlined,
                    size: 48, color: KhoTheme.muted),
                const SizedBox(height: 10),
                Text(
                  'Chưa có phiếu chuyển kho nào',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: KhoTheme.muted,
                  ),
                ),
              ],
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(stockTransfersProvider),
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: records.length,
            itemBuilder: (_, idx) {
              final r = records[idx];
              final isOut = r.fromStoreId == _currentStoreId;
              final badgeColor = isOut ? KhoTheme.amber : KhoTheme.green;
              final peerId = isOut ? r.toStoreId : r.fromStoreId;
              final peerName = storeNameMap[peerId] ?? 'Chi nhánh khác';
              final dt = DateTime.tryParse(r.createdAt)?.toLocal();
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: KhoTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            isOut ? 'XUẤT → $peerName' : 'NHẬN ← $peerName',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: badgeColor,
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (dt != null)
                          Text(
                            fmtDate.format(dt),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              color: KhoTheme.muted,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${r.transferNumber} · ${r.items.length} mặt hàng',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: KhoTheme.ink,
                            ),
                          ),
                        ),
                        if (canViewCost && r.totalValue > 0)
                          Text(
                            fmtVnd(r.totalValue),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: KhoTheme.navy,
                            ),
                          ),
                      ],
                    ),
                    if (r.items.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: r.items.take(6).map((it) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: KhoTheme.bg,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${it.productName} ×${fmtQty(it.quantity)} ${it.unit}',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                color: KhoTheme.ink,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                    if (r.note != null && r.note!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        r.note!,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: KhoTheme.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _TransferLine {
  final StockItem item;
  final TextEditingController qtyCtrl;

  _TransferLine({required this.item}) : qtyCtrl = TextEditingController(text: '1');

  double get qty =>
      double.tryParse(qtyCtrl.text.trim().replaceAll(',', '.')) ?? 0;

  void dispose() => qtyCtrl.dispose();
}
