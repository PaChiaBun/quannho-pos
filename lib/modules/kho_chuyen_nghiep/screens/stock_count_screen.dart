import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/services/store_auth_service.dart';
import '../../../core/theme/kho_theme.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../../core/utils/string_utils.dart';
import '../../kho/providers/kho_providers.dart';
import '../../kho/repository/kho_repository.dart';
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';
import 'stock_count_history_screen.dart';

/// Kiểm kê kho v2:
/// - Hỗ trợ nhập 2 đơn vị Nguyên + Lẻ (VD: 2 hộp + 350 ml) cho hàng có quy cách.
/// - Hỗ trợ Kiểm kê mù (ẩn sổ sách với nhân viên; tự động bật nếu không có quyền duyệt).
/// - Hỗ trợ Lưu nháp giữa chừng (tránh mất dữ liệu khi đếm kho lớn) & Lịch sử kiểm kê.
/// - Hiển thị tổng giá trị tiền chênh lệch trên hộp xác nhận (nếu có quyền xem giá vốn).
class StockCountScreen extends ConsumerStatefulWidget {
  const StockCountScreen({super.key});

  @override
  ConsumerState<StockCountScreen> createState() => _StockCountScreenState();
}

class _StockCountScreenState extends ConsumerState<StockCountScreen> {
  final _search = TextEditingController();
  final Map<String, TextEditingController> _wholeCtrls = {};
  final Map<String, TextEditingController> _subCtrls = {};
  final Map<String, double> _snapshot = {}; // sổ sách lúc bắt đầu đếm
  String _filter = 'all'; // all | ingredient | retail
  bool _isBlind = false;
  bool _blindInitialized = false;
  bool _saving = false;
  String? _draftCountId;
  ({StockCountRecord count, List<Map<String, dynamic>> items})? _pendingDraft;
  String _actorName = '';

  @override
  void initState() {
    super.initState();
    _initSession();
  }

  Future<void> _initSession() async {
    try {
      final info = await StoreAuthService.getStoreInfo();
      _actorName = (info['user_name'] ?? info['display_name'] ?? '').toString();
      final draft = await ref
          .read(khoProRepositoryProvider)
          .fetchLatestDraftStockCount();
      if (mounted && draft != null) {
        setState(() => _pendingDraft = draft);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _search.dispose();
    for (final c in _wholeCtrls.values) {
      c.dispose();
    }
    for (final c in _subCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  bool _isIngredient(StockItem i) =>
      i.productType == 'ingredient' || i.productType == 'semi_finished';

  bool _hasSubUnit(StockItem i) =>
      i.conversionRate > 0 && i.conversionUnit.isNotEmpty;

  double? _entered(StockItem i) {
    final wStr = _wholeCtrls[i.id]?.text.trim().replaceAll(',', '.') ?? '';
    final sStr = _subCtrls[i.id]?.text.trim().replaceAll(',', '.') ?? '';
    if (wStr.isEmpty && sStr.isEmpty) return null;
    if (_hasSubUnit(i)) {
      final w = wStr.isEmpty ? 0.0 : double.tryParse(wStr);
      final s = sStr.isEmpty ? 0.0 : double.tryParse(sStr);
      if (w == null || s == null || w < 0 || s < 0) return null;
      return combineStockUnits(w, s, i.conversionRate);
    }
    final v = double.tryParse(wStr);
    return (v != null && v >= 0) ? v : null;
  }

  void _restoreDraft(List<StockItem> items) {
    final draft = _pendingDraft;
    if (draft == null) return;
    final byId = {for (final i in items) i.id: i};
    setState(() {
      _draftCountId = draft.count.id;
      _isBlind = draft.count.isBlind;
      for (final row in draft.items) {
        final pid = (row['product_id'] ?? '').toString();
        final item = byId[pid];
        if (item == null) continue;
        final sys = (row['system_qty'] as num?)?.toDouble() ?? item.stockQty;
        final act = (row['actual_qty'] as num?)?.toDouble() ?? 0;
        _snapshot[pid] = sys;
        _wholeCtrls.putIfAbsent(pid, () => TextEditingController());
        _subCtrls.putIfAbsent(pid, () => TextEditingController());
        if (_hasSubUnit(item)) {
          final split = splitStockUnits(act, item.conversionRate);
          _wholeCtrls[pid]!.text = '${split.whole}';
          _subCtrls[pid]!.text = split.sub > 0 ? fmtQty(split.sub) : '';
        } else {
          _wholeCtrls[pid]!.text = fmtQty(act);
        }
      }
      _pendingDraft = null;
    });
    _toast('Đã khôi phục ${draft.items.length} mặt hàng từ phiếu nháp');
  }

  Future<void> _discardDraft() async {
    final draft = _pendingDraft;
    if (draft == null) return;
    await ref.read(khoProRepositoryProvider).cancelStockCountDraft(draft.count.id);
    if (mounted) {
      setState(() => _pendingDraft = null);
      _toast('Đã huỷ phiếu kiểm kê nháp');
    }
  }

  List<Map<String, dynamic>> _collectRows(List<StockItem> items) => [
        for (final i in items)
          if (_entered(i) != null)
            {
              'product_id': i.id,
              'system_qty': _snapshot[i.id] ?? i.stockQty,
              'actual_qty': _entered(i)!,
            },
      ];

  Future<void> _saveDraftOnly(List<StockItem> items) async {
    final rows = _collectRows(items);
    if (rows.isEmpty) {
      _toast('Chưa nhập số lượng mặt hàng nào để lưu nháp');
      return;
    }
    setState(() => _saving = true);
    try {
      final repo = ref.read(khoProRepositoryProvider);
      _draftCountId ??= await repo.createStockCount(
        note: _isBlind ? 'Kiểm kê mù (nháp)' : 'Kiểm kê nháp',
        countedBy: _actorName.isNotEmpty ? _actorName : null,
        isBlind: _isBlind,
      );
      await repo.saveStockCountItems(_draftCountId!, rows);
      ref.invalidate(stockCountRecordsProvider);
      HapticFeedback.lightImpact();
      if (mounted) {
        _toast('Đã lưu nháp ${rows.length} mặt hàng — có thể thoát và đếm tiếp sau');
      }
    } catch (e) {
      if (mounted) _toast('Lỗi lưu nháp: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _submit(List<StockItem> items, KhoProPerms perms) async {
    final rows = _collectRows(items);
    if (rows.isEmpty) {
      _toast('Chưa nhập số lượng thực tế cho mặt hàng nào');
      return;
    }

    // Nhân viên không có quyền duyệt kiểm kê → chỉ được nộp phiếu nháp cho Quản lý duyệt
    if (!perms.canApproveCount) {
      await _saveDraftOnly(items);
      if (mounted) {
        _toast('Đã gửi phiếu đếm (${rows.length} mặt hàng) chờ Quản lý / Chủ quán duyệt');
        Navigator.of(context).pop();
      }
      return;
    }

    final costMethod = ref.read(khoCostMethodProvider).value ?? 'latest';
    final changes = <({StockItem item, double actual, double system, double valueDiff})>[];
    double totalVarValue = 0;
    for (final i in items) {
      final v = _entered(i);
      if (v == null) continue;
      final system = _snapshot[i.id] ?? i.stockQty;
      if ((v - system).abs() > 0.0005) {
        final unitCost = effectiveUnitCost(
          i.costPriceLatest,
          i.costPrice,
          method: costMethod,
        );
        final vDiff = (v - system) * unitCost;
        totalVarValue += vDiff;
        changes.add((item: i, actual: v, system: system, valueDiff: vDiff));
      }
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Xác nhận kiểm kê',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
        ),
        content: SizedBox(
          width: 380,
          child: changes.isEmpty
              ? Text(
                  'Đã đếm ${rows.length} mặt hàng, toàn bộ khớp sổ sách.',
                  style: GoogleFonts.plusJakartaSans(),
                )
              : ListView(
                  shrinkWrap: true,
                  children: [
                    Text(
                      'Đã đếm ${rows.length} mặt hàng, ${changes.length} mặt hàng lệch:',
                      style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
                    ),
                    if (perms.canViewCost) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: (totalVarValue < 0 ? KhoTheme.red : KhoTheme.green)
                              .withValues(alpha: 0.09),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Tổng tiền chênh lệch: ${totalVarValue >= 0 ? '+' : '-'}${fmtMoney(totalVarValue.abs())}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: totalVarValue < 0 ? KhoTheme.red : KhoTheme.green,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    for (final c in changes)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text(
                          '• ${c.item.name}: sổ ${c.item.formatQty(c.system)} → đếm ${c.item.formatQty(c.actual)} '
                          '(${c.actual > c.system ? '+' : '-'}${c.item.formatQty((c.actual - c.system).abs())}'
                          '${perms.canViewCost && c.valueDiff.abs() >= 1 ? ' · ${c.valueDiff > 0 ? '+' : '-'}${fmtMoney(c.valueDiff.abs())}' : ''})',
                          style: GoogleFonts.plusJakartaSans(fontSize: 12.5),
                        ),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Quay lại'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xác nhận chốt'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() => _saving = true);
    try {
      final repo = ref.read(khoProRepositoryProvider);
      final countId = _draftCountId ??
          await repo.createStockCount(
            note: _isBlind ? 'Kiểm kê mù trên app' : 'Kiểm kê trên app',
            countedBy: _actorName.isNotEmpty ? _actorName : null,
            isBlind: _isBlind,
          );
      await repo.saveStockCountItems(countId, rows);
      final res = await repo.confirmStockCountV2(
        countId,
        confirmedBy: _actorName.isNotEmpty ? _actorName : null,
      );
      ref.invalidate(stockCountsProvider);
      ref.invalidate(stockCountRecordsProvider);
      ref.invalidate(allStockProvider);
      ref.invalidate(reorderSuggestionsProvider);
      ref.invalidate(expiringBatchesProvider);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      _toast(
        'Đã kiểm kê xong — điều chỉnh ${res.changed} mặt hàng'
        '${perms.canViewCost && res.totalVarianceValue.abs() >= 1 ? ' (${res.totalVarianceValue >= 0 ? '+' : '-'}${fmtMoney(res.totalVarianceValue.abs())})' : ''}',
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        _toast('Lỗi: ${e.toString().replaceFirst('Exception: ', '')}');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final stockAsync = ref.watch(allStockProvider);
    final recipeIds = ref.watch(recipeProductIdsProvider).value ?? const <String>{};
    final perms = ref.watch(khoProPermsProvider);

    if (!_blindInitialized) {
      _blindInitialized = true;
      if (!perms.canApproveCount) _isBlind = true;
    }

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      appBar: AppBar(
        backgroundColor: KhoTheme.navy,
        foregroundColor: Colors.white,
        title: Text(
          'Kiểm kê kho',
          style: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Lịch sử kiểm kê',
            icon: const Icon(Icons.history_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const StockCountHistoryScreen()),
            ),
          ),
        ],
      ),
      body: stockAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Lỗi: $e')),
        data: (all) {
          final active = all.where((i) => i.isActive && !i.isTopping).toList();
          final items = active.where((i) => !recipeIds.contains(i.id)).toList()
            ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          final byRecipe = active.length - items.length;
          for (final i in items) {
            _snapshot.putIfAbsent(i.id, () => i.stockQty);
            _wholeCtrls.putIfAbsent(i.id, () => TextEditingController());
            _subCtrls.putIfAbsent(i.id, () => TextEditingController());
          }
          final q = _search.text.trim().toLowerCase();
          final shown = items.where((i) {
            if (_filter == 'ingredient' && !_isIngredient(i)) return false;
            if (_filter == 'retail' && _isIngredient(i)) return false;
            return i.name.containsSearch(q);
          }).toList();
          final counted = items.where((i) => _entered(i) != null).length;

          return Column(children: [
            // Banner khôi phục phiếu nháp đang dở
            if (_pendingDraft != null)
              Container(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: KhoTheme.amber.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: KhoTheme.amber.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.restore_rounded, color: KhoTheme.amber, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Có phiếu kiểm kê nháp (${_pendingDraft!.items.length} món đã đếm)',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: KhoTheme.ink,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _discardDraft,
                      child: const Text('Huỷ', style: TextStyle(fontSize: 12)),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: KhoTheme.amber,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 32),
                      ),
                      onPressed: () => _restoreDraft(items),
                      child: const Text('Đếm tiếp', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),

            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: 'Tìm mặt hàng...',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final f in const [
                            ('all', 'Tất cả'),
                            ('ingredient', 'Nguyên liệu'),
                            ('retail', 'Hàng bán'),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(f.$2),
                                selected: _filter == f.$1,
                                onSelected: (_) => setState(() => _filter = f.$1),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilterChip(
                    avatar: Icon(
                      _isBlind
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      size: 15,
                    ),
                    label: const Text('Kiểm mù', style: TextStyle(fontSize: 12)),
                    selected: _isBlind,
                    onSelected: perms.canApproveCount
                        ? (v) => setState(() => _isBlind = v)
                        : null,
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _isBlind
                      ? 'Chế độ Kiểm kê mù đang bật (ẩn tồn sổ sách để đếm khách quan). Để trống = không kiểm mặt hàng đó.'
                      : 'Nhập số lượng ĐẾM THỰC TẾ (hàng có quy cách nhập 2 ô nguyên + lẻ). Để trống = bỏ qua.'
                          '${byRecipe > 0 ? ' Ẩn $byRecipe món bán theo công thức.' : ''}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11.5,
                    color: KhoTheme.muted,
                  ),
                ),
              ),
            ),

            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                itemCount: shown.length,
                itemBuilder: (_, idx) {
                  final i = shown[idx];
                  final system = _snapshot[i.id] ?? i.stockQty;
                  final v = _entered(i);
                  final diff = v == null ? null : v - system;
                  final hasSub = _hasSubUnit(i);

                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: v != null
                            ? KhoTheme.violet.withValues(alpha: 0.4)
                            : KhoTheme.border,
                      ),
                    ),
                    child: Row(children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              i.name,
                              style: GoogleFonts.plusJakartaSans(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 2),
                            if (!_isBlind)
                              Text(
                                'Sổ sách: ${i.formatQty(system)}',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  color: KhoTheme.muted,
                                ),
                              )
                            else
                              Text(
                                hasSub
                                    ? '1 ${i.unit} = ${fmtQty(i.conversionRate)} ${i.conversionUnit}'
                                    : 'Đơn vị: ${i.unit}',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11.5,
                                  color: KhoTheme.muted,
                                ),
                              ),
                            if (!_isBlind && diff != null && diff.abs() > 0.0005)
                              Text(
                                '${diff > 0 ? '+' : '-'}${i.formatQty(diff.abs())}',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: diff > 0 ? KhoTheme.green : KhoTheme.red,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (hasSub) ...[
                        SizedBox(
                          width: 78,
                          child: TextField(
                            controller: _wholeCtrls[i.id],
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                            textAlign: TextAlign.end,
                            decoration: InputDecoration(
                              labelText: i.unit,
                              border: const OutlineInputBorder(),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4),
                          child: Text('+', style: TextStyle(color: KhoTheme.muted)),
                        ),
                        SizedBox(
                          width: 82,
                          child: TextField(
                            controller: _subCtrls[i.id],
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                            textAlign: TextAlign.end,
                            decoration: InputDecoration(
                              labelText: i.conversionUnit,
                              border: const OutlineInputBorder(),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                      ] else
                        SizedBox(
                          width: 114,
                          child: TextField(
                            controller: _wholeCtrls[i.id],
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                            textAlign: TextAlign.end,
                            decoration: InputDecoration(
                              labelText: 'Thực tế',
                              suffixText: i.unit,
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                    ]),
                  );
                },
              ),
            ),

            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                child: Row(
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: _saving ? null : () => _saveDraftOnly(items),
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: const Text('Lưu nháp'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: FilledButton.icon(
                          onPressed:
                              _saving ? null : () => _submit(items, perms),
                          icon: _saving
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.fact_check_rounded),
                          label: Text(
                            perms.canApproveCount
                                ? 'Chốt kiểm kê ($counted đã đếm)'
                                : 'Gửi phiếu đếm ($counted món)',
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ]);
        },
      ),
    );
  }
}
