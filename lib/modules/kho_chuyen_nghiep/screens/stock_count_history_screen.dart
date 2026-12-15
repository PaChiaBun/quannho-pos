import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../../core/services/store_auth_service.dart';
import '../../../core/theme/kho_theme.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../kho/providers/kho_providers.dart';
import '../../kho/repository/kho_repository.dart';
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';

/// Lịch sử các phiên kiểm kê kho (ai kiểm, giờ kiểm, kiểm mù, tổng tiền lệch & chi tiết từng món).
class StockCountHistoryScreen extends ConsumerWidget {
  const StockCountHistoryScreen({super.key});

  String _fmtTime(String? iso) {
    final dt = DateTime.tryParse(iso ?? '');
    if (dt == null) return '—';
    return DateFormat('HH:mm dd/MM/yyyy').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recordsAsync = ref.watch(stockCountRecordsProvider);
    final perms = ref.watch(khoProPermsProvider);
    final stock = ref.watch(allStockProvider).value ?? const <StockItem>[];
    final stockById = {for (final s in stock) s.id: s};

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      appBar: AppBar(
        backgroundColor: KhoTheme.navy,
        foregroundColor: Colors.white,
        title: Text(
          'Lịch sử kiểm kê kho',
          style: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Làm mới',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => ref.invalidate(stockCountRecordsProvider),
          ),
        ],
      ),
      body: recordsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Lỗi: $e')),
        data: (records) {
          if (records.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.fact_check_outlined,
                      size: 56,
                      color: KhoTheme.muted.withValues(alpha: 0.45),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Chưa có phiên kiểm kê nào',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: KhoTheme.muted,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 32),
            itemCount: records.length,
            itemBuilder: (ctx, i) {
              final r = records[i];
              final isConfirmed = r.status == 'confirmed';
              final isDraft = r.status == 'draft';
              final statusColor = isConfirmed
                  ? KhoTheme.green
                  : isDraft
                      ? KhoTheme.amber
                      : KhoTheme.muted;
              final statusLabel = isConfirmed
                  ? 'Đã chốt'
                  : isDraft
                      ? 'Nháp'
                      : 'Đã huỷ';

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: KhoTheme.border),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _showDetailSheet(
                    context,
                    ref,
                    r,
                    stockById,
                    perms: perms,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            isConfirmed
                                ? Icons.fact_check_rounded
                                : Icons.edit_note_rounded,
                            color: statusColor,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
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
                                    _fmtTime(r.confirmedAt ?? r.createdAt),
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: KhoTheme.ink,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: statusColor.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      statusLabel,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: statusColor,
                                      ),
                                    ),
                                  ),
                                  if (r.isBlind)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: KhoTheme.violet
                                            .withValues(alpha: 0.12),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: const Text(
                                        'Kiểm mù',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: KhoTheme.violet,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                [
                                  if (r.countedBy?.isNotEmpty == true)
                                    'Kiểm: ${r.countedBy}',
                                  if (r.confirmedBy?.isNotEmpty == true &&
                                      r.confirmedBy != r.countedBy)
                                    'Duyệt: ${r.confirmedBy}',
                                  if (r.note?.isNotEmpty == true) r.note!,
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11.5,
                                  color: KhoTheme.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (perms.canViewCost && isConfirmed) ...[
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                r.totalVarianceValue == 0
                                    ? 'Khớp 100%'
                                    : '${r.totalVarianceValue > 0 ? '+' : '-'}${fmtMoney(r.totalVarianceValue.abs())}',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w900,
                                  color: r.totalVarianceValue < 0
                                      ? KhoTheme.red
                                      : KhoTheme.green,
                                ),
                              ),
                              const Text(
                                'chênh lệch',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: KhoTheme.muted,
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: KhoTheme.muted,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  void _showDetailSheet(
    BuildContext context,
    WidgetRef ref,
    StockCountRecord record,
    Map<String, StockItem> stockById, {
    required KhoProPerms perms,
  }) {
    final canViewCost = perms.canViewCost;
    final canApproveDraft = perms.canApproveCount && record.status == 'draft';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => DraggableScrollableSheet(
        initialChildSize: 0.78,
        maxChildSize: 0.94,
        minChildSize: 0.45,
        builder: (_, ctrl) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: FutureBuilder<List<StockCountItemDetail>>(
            future: ref
                .read(khoProRepositoryProvider)
                .fetchStockCountItemDetails(record.id, stockById),
            builder: (_, snap) {
              final items = snap.data ?? const <StockCountItemDetail>[];
              return ListView(
                controller: ctrl,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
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
                  const SizedBox(height: 12),
                  Text(
                    'Chi tiết phiên kiểm kê',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: KhoTheme.navy,
                    ),
                  ),
                  Text(
                    '${_fmtTime(record.confirmedAt ?? record.createdAt)} · ${items.length} mặt hàng đã đếm',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      color: KhoTheme.muted,
                    ),
                  ),
                  if (canApproveDraft && items.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: KhoTheme.red,
                              side: const BorderSide(color: KhoTheme.red),
                            ),
                            onPressed: () async {
                              await ref
                                  .read(khoProRepositoryProvider)
                                  .cancelStockCountDraft(record.id);
                              ref.invalidate(stockCountRecordsProvider);
                              ref.invalidate(stockCountsProvider);
                              if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                            },
                            icon: const Icon(Icons.close_rounded, size: 16),
                            label: const Text('Huỷ phiếu nháp'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: KhoTheme.green,
                            ),
                            onPressed: () async {
                              try {
                                final info =
                                    await StoreAuthService.getStoreInfo();
                                final actor = (info['user_name'] ??
                                        info['display_name'] ??
                                        '')
                                    .toString();
                                final res = await ref
                                    .read(khoProRepositoryProvider)
                                    .confirmStockCountV2(
                                      record.id,
                                      confirmedBy:
                                          actor.isNotEmpty ? actor : null,
                                    );
                                ref.invalidate(stockCountRecordsProvider);
                                ref.invalidate(stockCountsProvider);
                                ref.invalidate(allStockProvider);
                                ref.invalidate(reorderSuggestionsProvider);
                                HapticFeedback.mediumImpact();
                                if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Đã duyệt phiếu kiểm kê — điều chỉnh ${res.changed} mặt hàng',
                                      ),
                                      backgroundColor: KhoTheme.green,
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Lỗi duyệt phiếu: $e'),
                                      backgroundColor: KhoTheme.red,
                                    ),
                                  );
                                }
                              }
                            },
                            icon: const Icon(Icons.check_circle_rounded,
                                size: 16),
                            label: const Text('Duyệt & chốt'),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  if (snap.connectionState == ConnectionState.waiting)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (items.isEmpty)
                    const Text('Không có dòng kiểm kê nào.')
                  else
                    for (final it in items)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFAF9F7),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: KhoTheme.border),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    it.productName,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: KhoTheme.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Sổ: ${fmtStock(it.systemQty, it.unit, conversionRate: it.conversionRate, conversionUnit: it.conversionUnit)} → Đếm: ${fmtStock(it.actualQty, it.unit, conversionRate: it.conversionRate, conversionUnit: it.conversionUnit)}',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 11.5,
                                      color: KhoTheme.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  it.diff.abs() <= 0.0005
                                      ? 'Khớp'
                                      : fmtStockDelta(
                                          it.diff,
                                          it.unit,
                                          conversionRate: it.conversionRate,
                                          conversionUnit: it.conversionUnit,
                                        ),
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: it.diff.abs() <= 0.0005
                                        ? KhoTheme.green
                                        : it.diff > 0
                                            ? KhoTheme.green
                                            : KhoTheme.red,
                                  ),
                                ),
                                if (canViewCost && it.varianceValue.abs() >= 1)
                                  Text(
                                    '${it.varianceValue > 0 ? '+' : '-'}${fmtMoney(it.varianceValue.abs())}',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: it.varianceValue < 0
                                          ? KhoTheme.red
                                          : KhoTheme.green,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
