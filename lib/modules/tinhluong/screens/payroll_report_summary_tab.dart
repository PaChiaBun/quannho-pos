// lib/modules/tinhluong/screens/payroll_report_summary_tab.dart
// Tab Lương & lối tắt Báo cáo lương tích hợp ngay trong Module Báo cáo
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/providers/permission_provider.dart';
import '../../../core/utils/money_formatter.dart' show fmtVnd;
import '../providers/tinhluong_providers.dart';
import '../repository/tinhluong_repository.dart';
import 'payroll_report_screen.dart';
import 'period_detail_screen.dart';
import 'staff_salary_config_screen.dart';
import 'tinhluong_screen.dart';

const _kNavy = Color(0xFF1C2151);
const _kNavyLight = Color(0xFF2A3A8F);
const _kOrange = Color(0xFFFF6B35);
const _kGreen = Color(0xFF0F9D69);
const _kAmber = Color(0xFFD97706);
const _kBorder = Color(0xFFE8E2DA);
const _kMuted = Color(0xFF7B746C);

String _fmtDateShort(String iso) {
  final parts = iso.split('T').first.split('-');
  if (parts.length == 3) return '${parts[2]}/${parts[1]}/${parts[0]}';
  return iso;
}

(String, Color) _periodStatusMeta(String status) {
  switch (status) {
    case 'paid':
      return ('Đã trả', _kGreen);
    case 'approved':
      return ('Đã duyệt', const Color(0xFF2563EB));
    case 'pending_review':
      return ('Chờ duyệt', _kAmber);
    default:
      return ('Nháp', Colors.grey);
  }
}

/// Dải lối tắt gọn trong tab Báo cáo › Nhân viên, dẫn thẳng sang Báo cáo lương & Cấu hình lương.
class PayrollReportShortcutBanner extends ConsumerWidget {
  const PayrollReportShortcutBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final modules = ref.watch(activeModulesProvider).value ?? const [];
    final payrollOn = modules.any((m) => m.id == 'tinhluong' && m.isActive);
    if (!payrollOn) return const SizedBox.shrink();

    final perms = ref.watch(userActionPermsProvider).value ?? const <String>{};
    final canView = perms.contains('tinhluong.view_all');
    final canConfig = perms.contains('tinhluong.manage_config');
    if (!canView && !canConfig) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kNavy.withValues(alpha: 0.14)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _kNavy.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.payments_rounded,
              color: _kNavy,
              size: 19,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Liên kết Tính Lương',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _kNavy,
                  ),
                ),
                Text(
                  'Xem lương tạm tính theo ca hoặc chỉnh mức lương',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (canView)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const PayrollReportScreen(),
                    ),
                  ),
                  child: const Text(
                    'Báo cáo lương',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              if (canConfig)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _kNavy,
                    side: const BorderSide(color: Color(0xFFCBD2E6)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const StaffSalaryConfigScreen(),
                    ),
                  ),
                  child: const Text(
                    'Cấu hình',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Tab "Lương" nằm ngay trong Module Báo cáo, tổng hợp kỳ lương & dẫn thẳng tới Báo cáo lương chi tiết / Cấu hình lương.
class PayrollReportSummaryTab extends ConsumerWidget {
  const PayrollReportSummaryTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final modulesAsync = ref.watch(activeModulesProvider);
    final modules = modulesAsync.value ?? const [];
    final payrollOn = modules.any((m) => m.id == 'tinhluong' && m.isActive);

    if (!modulesAsync.isLoading && !payrollOn) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: const BoxDecoration(
                  color: Color(0xFFF5F3EF),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.payments_outlined,
                  size: 46,
                  color: _kMuted,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Module Tính Lương đang tắt',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: _kNavy,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Bật module Tính Lương trong Cài đặt để xem báo cáo lương và quỹ lương tại đây.',
                style: TextStyle(fontSize: 13, color: _kMuted),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final permsAsync = ref.watch(userActionPermsProvider);
    return permsAsync.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: _kNavy),
      ),
      error: (_, _) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Không thể kiểm tra quyền xem báo cáo lương.',
              style: TextStyle(color: Colors.red),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => ref.invalidate(userActionPermsProvider),
              child: const Text('Thử lại'),
            ),
          ],
        ),
      ),
      data: (perms) {
        if (!perms.contains('tinhluong.view_all')) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 48,
                    color: Colors.grey[500],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Bạn không có quyền xem báo cáo lương',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: _kNavy,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Liên hệ Chủ quán nếu bạn cần quyền xem báo cáo lương toàn quán.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: Colors.grey[600]),
                  ),
                ],
              ),
            ),
          );
        }

        final canConfig = perms.contains('tinhluong.manage_config');
        final periodsAsync = ref.watch(payrollPeriodsProvider);
        final configsAsync = ref.watch(staffSalaryConfigsProvider);

        return RefreshIndicator(
          color: _kNavy,
          onRefresh: () async {
            ref.invalidate(payrollPeriodsProvider);
            ref.invalidate(staffSalaryConfigsProvider);
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
            children: [
              _buildHeroCard(
                context,
                periods: periodsAsync.value ?? const [],
                configuredCount: configsAsync.value?.length ?? 0,
                isLoading: periodsAsync.isLoading,
                canConfig: canConfig,
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF8F0),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFED7AA)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 17,
                      color: _kOrange,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Báo cáo lương tổng hợp giờ chấm công và mức lương đã cấu hình. Khi đã chi trả lương, nhớ ghi khoản chi ở Thu Chi ("Lương nhân viên") để tab Tài chính khớp lợi nhuận.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF9A3412),
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Các kỳ lương gần đây',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: _kNavy,
                ),
              ),
              const SizedBox(height: 10),
              periodsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: CircularProgressIndicator(color: _kNavy),
                  ),
                ),
                error: (_, _) => Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _kBorder),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Không thể tải danh sách kỳ lương.',
                        style: TextStyle(color: Colors.red),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: () => ref.invalidate(payrollPeriodsProvider),
                        child: const Text('Thử lại'),
                      ),
                    ],
                  ),
                ),
                data: (periods) {
                  if (periods.isEmpty) {
                    return Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: _kBorder),
                      ),
                      child: Column(
                        children: [
                          Icon(
                            Icons.receipt_long_outlined,
                            size: 40,
                            color: Colors.grey[400],
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Chưa có kỳ lương nào',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: _kNavy,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Bạn vẫn có thể xem "Báo cáo lương chi tiết" để theo dõi lương ca tạm tính thời gian thực.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey[600],
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  return Column(
                    children: periods.take(6).map((period) {
                      final (label, color) = _periodStatusMeta(period.status);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _kBorder),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  PeriodDetailScreen(period: period),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              period.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w800,
                                                color: _kNavy,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: color.withValues(
                                                alpha: 0.12,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              label,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: color,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${_fmtDateShort(period.fromDate)} → ${_fmtDateShort(period.toDate)}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.grey[600],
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
                                      fmtVnd(period.totalAmount),
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: _kNavy,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    const Text(
                                      'Xem chi tiết ›',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: _kOrange,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeroCard(
    BuildContext context, {
    required List<PayrollPeriodModel> periods,
    required int configuredCount,
    required bool isLoading,
    required bool canConfig,
  }) {
    final latest = periods.firstOrNull;
    final paidCount = periods.where((p) => p.status == 'paid').length;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [_kNavy, _kNavyLight],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: _kNavy.withValues(alpha: 0.16),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.payments_rounded,
                color: Colors.white,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'BÁO CÁO QUỸ LƯƠNG',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$configuredCount NV đã cài lương',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(color: _kOrange),
            )
          else if (latest != null) ...[
            Text(
              'Kỳ gần nhất: ${latest.name}',
              style: const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
            const SizedBox(height: 4),
            Text(
              fmtVnd(latest.totalAmount),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${periods.length} kỳ lương · $paidCount kỳ đã chốt trả',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ] else ...[
            const Text(
              'Chưa lập kỳ lương',
              style: TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Mở Báo cáo lương chi tiết để theo dõi lương ca tạm tính theo giờ chấm công.',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _kOrange,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PayrollReportScreen(targetPeriod: latest),
                  ),
                ),
                icon: const Icon(Icons.bar_chart_rounded, size: 18),
                label: const Text(
                  'Báo cáo lương chi tiết',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (canConfig)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const StaffSalaryConfigScreen(),
                    ),
                  ),
                  icon: const Icon(Icons.tune_rounded, size: 17),
                  label: const Text(
                    'Cấu hình lương',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const TinhLuongScreen()),
                ),
                icon: const Icon(Icons.account_balance_wallet_outlined, size: 17),
                label: const Text(
                  'Sổ Tính Lương',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
