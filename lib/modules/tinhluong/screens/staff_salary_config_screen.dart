// lib/modules/tinhluong/screens/staff_salary_config_screen.dart
// Màn hình cấu hình lương theo vị trí & từng nhân viên (giao diện thống nhất F&B)
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/permission_provider.dart';
import '../../../core/providers/session_provider.dart';
import '../../../core/services/staff_service.dart';
import '../../../core/services/store_auth_service.dart';
import '../repository/staff_salary_config_repository.dart';
import '../repository/tinhluong_repository.dart';
import 'payroll_report_screen.dart';

// ─── Design Tokens ───────────────────────────────────────────────────────────

const _kNavy = Color(0xFF1C2151);
const _kOrange = Color(0xFFFF6B35);
const _kCream = Color(0xFFFFF8F0);
const _kGreen = Color(0xFF0F9D69);
const _kAmber = Color(0xFFD97706);
const _kBorder = Color(0xFFE5E7F0);
const _kSurface = Color(0xFFF7F8FC);

// ─── Provider ────────────────────────────────────────────────────────────────

final staffSalaryConfigsProvider =
    FutureProvider.autoDispose<List<StaffSalaryConfig>>((ref) {
      return StaffSalaryConfigRepo.fetchAll();
    });

class _SalaryRosterItem {
  final StaffMember staff;
  final StaffSalaryConfig? config;

  const _SalaryRosterItem({required this.staff, required this.config});
}

final _salaryRosterProvider =
    FutureProvider.autoDispose<List<_SalaryRosterItem>>((ref) async {
      final storeId = ref.watch(sessionProvider)?.storeId;
      if (storeId == null || storeId.isEmpty) {
        throw StateError('Không xác định được cửa hàng hiện tại.');
      }
      final results = await Future.wait([
        StaffService.getStaffList(storeId),
        ref.watch(staffSalaryConfigsProvider.future),
      ]);
      final staff = results[0] as List<StaffMember>;
      final configs = results[1] as List<StaffSalaryConfig>;
      final configByUser = {
        for (final config in configs) config.userId: config,
      };
      return staff
          .map(
            (member) => _SalaryRosterItem(
              staff: member,
              config: configByUser[member.userId],
            ),
          )
          .toList();
    });

bool _isOwnerItem(_SalaryRosterItem item) {
  final raw = item.staff.role.trim().toLowerCase();
  return item.staff.isOwner ||
      raw == 'owner' ||
      raw == 'chủ quán' ||
      StaffService.canonicalRole(raw) == 'owner';
}

// ─── Screen ──────────────────────────────────────────────────────────────────

class StaffSalaryConfigScreen extends ConsumerStatefulWidget {
  const StaffSalaryConfigScreen({super.key});

  @override
  ConsumerState<StaffSalaryConfigScreen> createState() =>
      _StaffSalaryConfigScreenState();
}

class _StaffSalaryConfigScreenState
    extends ConsumerState<StaffSalaryConfigScreen> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final permsAsync = ref.watch(userActionPermsProvider);

    return permsAsync.when(
      loading: () => const Scaffold(
        backgroundColor: _kCream,
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Scaffold(
        backgroundColor: _kCream,
        appBar: AppBar(
          backgroundColor: _kNavy,
          foregroundColor: Colors.white,
          title: const Text('Cấu hình lương'),
        ),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Không thể kiểm tra quyền truy cập',
                style: TextStyle(color: Colors.red),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 44,
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Quay lại'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 44,
                    child: OutlinedButton(
                      onPressed: () => ref.invalidate(userActionPermsProvider),
                      child: const Text('Thử lại'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      data: (perms) {
        if (!perms.contains('tinhluong.manage_config')) {
          return Scaffold(
            backgroundColor: _kCream,
            appBar: AppBar(
              backgroundColor: _kNavy,
              foregroundColor: Colors.white,
              title: const Text('Cấu hình lương'),
            ),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Bạn không có quyền quản lý cấu hình lương',
                    style: TextStyle(color: Colors.grey),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 44,
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Quay lại'),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final canViewReport = perms.contains('tinhluong.view_all');
        final async = ref.watch(_salaryRosterProvider);

        return Scaffold(
          backgroundColor: _kCream,
          resizeToAvoidBottomInset: false,
          appBar: AppBar(
            backgroundColor: _kNavy,
            foregroundColor: Colors.white,
            title: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cấu hình lương',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
                ),
                Text(
                  'Thiết lập mức lương & phụ cấp cho quán',
                  style: TextStyle(fontSize: 11, color: Colors.white70),
                ),
              ],
            ),
            actions: [
              if (canViewReport)
                IconButton(
                  tooltip: 'Báo cáo lương',
                  icon: const Icon(Icons.bar_chart_rounded, color: Colors.white),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const PayrollReportScreen(),
                    ),
                  ),
                ),
              IconButton(
                tooltip: 'Làm mới',
                icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                onPressed: () {
                  ref.invalidate(staffSalaryConfigsProvider);
                  ref.invalidate(_salaryRosterProvider);
                },
              ),
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1160),
              child: async.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => _ErrorView(
                  message:
                      'Không thể tải danh sách cấu hình. Vui lòng thử lại.',
                  onRetry: () {
                    ref.invalidate(staffSalaryConfigsProvider);
                    ref.invalidate(_salaryRosterProvider);
                  },
                ),
                data: (items) => _buildBody(context, items),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, List<_SalaryRosterItem> items) {
    final staffOnly = items.where((i) => !_isOwnerItem(i)).toList();
    final configuredCount = staffOnly.where((i) => i.config != null).length;
    final totalCount = staffOnly.length;
    final missingCount = totalCount - configuredCount;
    final allDone = totalCount > 0 && missingCount == 0;
    final progress = totalCount == 0 ? 1.0 : configuredCount / totalCount;

    return Column(
      children: [
        Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: _kBorder)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: (allDone ? _kGreen : _kOrange).withValues(
                        alpha: 0.12,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      allDone
                          ? Icons.verified_rounded
                          : Icons.assignment_late_outlined,
                      size: 19,
                      color: allDone ? _kGreen : _kOrange,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          totalCount == 0
                              ? 'Chưa có nhân viên cần cài lương'
                              : allDone
                              ? 'Đã cài đủ lương cho tất cả nhân viên'
                              : 'Còn $missingCount nhân viên chưa cài lương',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: _kNavy,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Cài chung theo vị trí cho nhanh, rồi chỉnh riêng từng người nếu khác mức.',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.grey[600],
                            fontSize: 11.5,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  _CoverageBadge(
                    configured: configuredCount,
                    total: totalCount,
                  ),
                ],
              ),
              if (totalCount > 0) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 5,
                    backgroundColor: const Color(0xFFEEEFF5),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      allDone ? _kGreen : _kOrange,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  style: SegmentedButton.styleFrom(
                    selectedBackgroundColor: _kOrange,
                    selectedForegroundColor: Colors.white,
                    foregroundColor: _kNavy,
                    side: const BorderSide(color: Color(0xFFD5D9E8)),
                    textStyle: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  segments: const [
                    ButtonSegment(
                      value: 0,
                      icon: Icon(Icons.groups_outlined, size: 18),
                      label: Text('Theo vị trí'),
                    ),
                    ButtonSegment(
                      value: 1,
                      icon: Icon(Icons.person_outline, size: 18),
                      label: Text('Theo nhân viên'),
                    ),
                  ],
                  selected: {_tabIndex},
                  onSelectionChanged: (value) =>
                      setState(() => _tabIndex = value.first),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? const _EmptyRosterView()
              : _tabIndex == 0
              ? _PolicyTabView(items: items)
              : _EmployeeTabView(
                  items: items,
                  onEdit: (item) => _showEditSheet(
                    context,
                    existing: item.config,
                    initialStaff: item.staff,
                  ),
                ),
        ),
      ],
    );
  }

  void _showEditSheet(
    BuildContext context, {
    required StaffSalaryConfig? existing,
    StaffMember? initialStaff,
  }) {
    _showResponsiveEditor(
      context,
      width: 560,
      builder: (isSidePanel) => _EditSheet(
        existing: existing,
        initialStaff: initialStaff,
        isSidePanel: isSidePanel,
        onSaved: () {
          ref.invalidate(staffSalaryConfigsProvider);
          ref.invalidate(_salaryRosterProvider);
        },
      ),
    );
  }
}

void _showResponsiveEditor(
  BuildContext context, {
  required Widget Function(bool isSidePanel) builder,
  required double width,
}) {
  if (MediaQuery.sizeOf(context).width >= 700) {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'Đóng',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final maxWidth = MediaQuery.sizeOf(dialogContext).width;
        final drawerWidth = width > maxWidth ? maxWidth : width;
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  final focus = FocusManager.instance.primaryFocus;
                  final hasInputFocus =
                      focus != null && focus is! FocusScopeNode;
                  final kbVisible =
                      MediaQuery.viewInsetsOf(dialogContext).bottom > 0;
                  if (hasInputFocus || kbVisible) {
                    FocusManager.instance.primaryFocus?.unfocus();
                    return;
                  }
                  Navigator.of(dialogContext).maybePop();
                },
                child: const SizedBox.expand(),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Material(
                color: Colors.transparent,
                child: SizedBox(
                  width: drawerWidth,
                  height: double.infinity,
                  child: builder(true),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (_, animation, secondaryAnimation, dialog) =>
          SlideTransition(
            position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                ),
            child: dialog,
          ),
    );
    return;
  }
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (_) => builder(false),
  );
}

// ─── Role & Mode Metadata ────────────────────────────────────────────────────

String _roleLabel(String role) {
  switch (role.trim().toLowerCase()) {
    case 'owner':
      return 'Chủ quán';
    case 'manager':
      return 'Quản lý';
    case 'cashier':
      return 'Thu ngân';
    case 'waiter':
      return 'Phục vụ';
    case 'kitchen':
      return 'Bếp';
    case 'stock':
      return 'Kho';
    default:
      return role.trim().isEmpty ? 'Chưa có vị trí' : role.trim();
  }
}

IconData _roleIcon(String role) {
  switch (StaffService.canonicalRole(role)) {
    case 'owner':
      return Icons.workspace_premium_rounded;
    case 'manager':
      return Icons.manage_accounts_rounded;
    case 'cashier':
      return Icons.point_of_sale_rounded;
    case 'waiter':
      return Icons.room_service_rounded;
    case 'kitchen':
      return Icons.restaurant_rounded;
    case 'stock':
      return Icons.inventory_2_rounded;
    default:
      return Icons.badge_outlined;
  }
}

class _SalaryModeMeta {
  final String code;
  final String label;
  final String shortDesc;
  final IconData icon;

  const _SalaryModeMeta({
    required this.code,
    required this.label,
    required this.shortDesc,
    required this.icon,
  });
}

const List<_SalaryModeMeta> _kSalaryModes = [
  _SalaryModeMeta(
    code: 'M1',
    label: 'Theo giờ',
    shortDesc:
        'Phù hợp nhân viên part-time / ca linh hoạt. Lương = giờ làm thực tế × đơn giá giờ.',
    icon: Icons.schedule_rounded,
  ),
  _SalaryModeMeta(
    code: 'M2',
    label: 'Lương tháng',
    shortDesc:
        'Phù hợp nhân viên full-time. Hưởng trọn lương cố định mỗi tháng; giờ tăng ca (OT) tự quy đổi từ lương tháng.',
    icon: Icons.calendar_month_rounded,
  ),
  _SalaryModeMeta(
    code: 'M3',
    label: 'Tháng + OT',
    shortDesc:
        'Lương cố định mỗi tháng cộng thêm tiền tăng ca tính theo đơn giá 1 giờ OT riêng do quán cài.',
    icon: Icons.more_time_rounded,
  ),
  _SalaryModeMeta(
    code: 'M4',
    label: 'Theo ngày',
    shortDesc:
        'Tính theo số ngày có chấm công đi làm thực tế × đơn giá ngày công (nghỉ ngày nào không tính ngày đó).',
    icon: Icons.today_rounded,
  ),
  _SalaryModeMeta(
    code: 'M5',
    label: 'Kết hợp',
    shortDesc:
        'Tự cộng nhiều khoản cùng lúc (lương nền tháng + đơn giá giờ + đơn giá ngày) cho các trường hợp đặc biệt.',
    icon: Icons.tune_rounded,
  ),
];

_SalaryModeMeta _modeMeta(String mode) => _kSalaryModes.firstWhere(
  (m) => m.code == mode,
  orElse: () => _kSalaryModes.first,
);

String _modeLabel(String mode) => _modeMeta(mode).label;

String _formatGroupedDigits(int value) {
  final digits = value.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buf.write('.');
    }
    buf.write(digits[i]);
  }
  return value < 0 ? '-$buf' : '$buf';
}

String _formatVndCompact(double value) {
  final n = value.round();
  if (n >= 1000000 && n % 100000 == 0) {
    final tr = n / 1000000;
    final text = tr == tr.roundToDouble()
        ? '${tr.round()}'
        : tr.toStringAsFixed(1).replaceAll('.', ',');
    return '${text}tr';
  }
  if (n >= 1000 && n % 1000 == 0) {
    return '${n ~/ 1000}k';
  }
  return '${_formatGroupedDigits(n)}đ';
}

String _formatVndFull(double value) => '${_formatGroupedDigits(value.round())} đ';

String _formatDecimalClean(double value) {
  if (value == value.roundToDouble()) return '${value.round()}';
  return value.toStringAsFixed(1);
}

String _primaryRateSummary(StaffSalaryConfig c) {
  switch (c.salaryMode) {
    case 'M1':
      return '${_formatVndFull(c.hourlyRate)}/giờ';
    case 'M2':
      return '${_formatVndFull(c.baseSalary)}/tháng';
    case 'M3':
      return '${_formatVndCompact(c.baseSalary)}/tháng + ${_formatVndCompact(c.hourlyRate)}/h OT';
    case 'M4':
      return '${_formatVndFull(c.dailyRate)}/ngày';
    case 'M5':
      final parts = <String>[];
      if (c.baseSalary > 0) parts.add('${_formatVndCompact(c.baseSalary)}/th');
      if (c.hourlyRate > 0) parts.add('${_formatVndCompact(c.hourlyRate)}/h');
      if (c.dailyRate > 0) parts.add('${_formatVndCompact(c.dailyRate)}/ng');
      return parts.isEmpty ? 'Tùy chỉnh' : parts.join(' + ');
    default:
      return _modeLabel(c.salaryMode);
  }
}

List<String> _configDetailChips(StaffSalaryConfig c) {
  final chips = <String>[
    'OT >${_formatDecimalClean(c.otThresholdHours)}h · ×${_formatDecimalClean(c.otMultiplier)}',
  ];
  final extras = c.fixedBonus + c.attendanceBonus + c.fixedAllowance;
  if (extras > 0) {
    chips.add('Thưởng/PC +${_formatVndCompact(extras)}');
  }
  if (c.deductionPerLate > 0) {
    chips.add('Trễ −${_formatVndCompact(c.deductionPerLate)}');
  } else {
    chips.add('Không phạt trễ');
  }
  return chips;
}

// ─── Header Coverage Badge & Empty View ──────────────────────────────────────

class _CoverageBadge extends StatelessWidget {
  final int configured;
  final int total;

  const _CoverageBadge({required this.configured, required this.total});

  @override
  Widget build(BuildContext context) {
    final complete = total > 0 && configured == total;
    final color = total == 0
        ? Colors.grey
        : complete
        ? _kGreen
        : _kAmber;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$configured/$total',
            style: TextStyle(
              color: color,
              fontSize: 15,
              fontWeight: FontWeight.w800,
              height: 1.1,
            ),
          ),
          Text(
            'đã cài',
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyRosterView extends StatelessWidget {
  const _EmptyRosterView();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.groups_outlined, size: 64, color: Colors.grey),
          SizedBox(height: 12),
          Text(
            'Chưa có nhân viên để thiết lập lương',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: _kNavy,
            ),
          ),
        ],
      ),
    ),
  );
}

// ─── Responsive Natural-Height Grid Builder (Zero Dead Whitespace) ───────────

class _ResponsiveCardList extends StatelessWidget {
  final List<Widget> cards;
  final List<Widget> trailingSections;
  final EdgeInsetsGeometry padding;

  const _ResponsiveCardList({
    required this.cards,
    this.trailingSections = const [],
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 28),
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 1060
            ? 3
            : constraints.maxWidth >= 660
            ? 2
            : 1;

        final rows = <Widget>[];
        if (columns == 1) {
          for (var i = 0; i < cards.length; i++) {
            if (i > 0) rows.add(const SizedBox(height: 12));
            rows.add(cards[i]);
          }
        } else {
          for (var i = 0; i < cards.length; i += columns) {
            if (i > 0) rows.add(const SizedBox(height: 14));
            final rowChildren = <Widget>[];
            for (var col = 0; col < columns; col++) {
              if (col > 0) rowChildren.add(const SizedBox(width: 14));
              final idx = i + col;
              rowChildren.add(
                Expanded(
                  child: idx < cards.length ? cards[idx] : const SizedBox(),
                ),
              );
            }
            rows.add(
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: rowChildren,
                ),
              ),
            );
          }
        }

        if (trailingSections.isNotEmpty) {
          if (rows.isNotEmpty) rows.add(const SizedBox(height: 18));
          rows.addAll(trailingSections);
        }

        return ListView(
          padding: padding,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: rows,
        );
      },
    );
  }
}

// ─── Tab 0: Theo vị trí ──────────────────────────────────────────────────────

class _PolicyTabView extends StatelessWidget {
  final List<_SalaryRosterItem> items;

  const _PolicyTabView({required this.items});

  @override
  Widget build(BuildContext context) {
    final staffItems = items.where((i) => !_isOwnerItem(i)).toList();
    final ownerItems = items.where(_isOwnerItem).toList();

    final grouped = <String, List<_SalaryRosterItem>>{};
    for (final item in staffItems) {
      grouped.putIfAbsent(item.staff.role, () => []).add(item);
    }

    // Đẩy các vị trí còn người chưa cài lương lên đầu, sau đó sắp xếp theo tên vị trí
    final roles = grouped.keys.toList()
      ..sort((a, b) {
        final aMissing = grouped[a]!.where((i) => i.config == null).length;
        final bMissing = grouped[b]!.where((i) => i.config == null).length;
        if ((aMissing > 0) != (bMissing > 0)) {
          return aMissing > 0 ? -1 : 1;
        }
        return _roleLabel(a).compareTo(_roleLabel(b));
      });

    final cards = roles
        .map((role) => _PolicyCard(rawRole: role, items: grouped[role]!))
        .toList();

    final trailing = <Widget>[];
    if (staffItems.isEmpty) {
      trailing.add(
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _kBorder),
          ),
          child: Row(
            children: [
              const Icon(Icons.info_outline_rounded, color: _kNavy, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Quán chưa có tài khoản nhân viên nào khác ngoài Chủ quán. Khi nhân viên tham gia quán, vị trí của họ sẽ xuất hiện tại đây.',
                  style: TextStyle(
                    color: Colors.grey[700],
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      trailing.add(const SizedBox(height: 12));
    }

    if (ownerItems.isNotEmpty) {
      final ownerHasConfig = ownerItems.any((i) => i.config != null);
      trailing.add(
        _OwnerOptionalSection(
          items: ownerItems,
          initiallyExpanded: ownerHasConfig,
        ),
      );
    }

    return _ResponsiveCardList(cards: cards, trailingSections: trailing);
  }
}

class _OwnerOptionalSection extends StatelessWidget {
  final List<_SalaryRosterItem> items;
  final bool initiallyExpanded;

  const _OwnerOptionalSection({
    required this.items,
    required this.initiallyExpanded,
  });

  @override
  Widget build(BuildContext context) {
    final ownerHasConfig = items.any((i) => i.config != null);
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kBorder),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: const ValueKey('owner_optional_salary_section'),
          initiallyExpanded: initiallyExpanded,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          leading: Icon(
            Icons.workspace_premium_rounded,
            size: 20,
            color: Colors.grey[600],
          ),
          title: Row(
            children: [
              const Flexible(
                child: Text(
                  'Chủ quán (không bắt buộc)',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: _kNavy,
                  ),
                ),
              ),
              if (ownerHasConfig) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _kGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'Đã cài',
                    style: TextStyle(
                      color: _kGreen,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
          subtitle: Text(
            'Mặc định chủ quán không cần cài lương — chỉ mở nếu tự chấm công nhận lương.',
            style: TextStyle(fontSize: 11.5, color: Colors.grey[600]),
          ),
          children: [
            _PolicyCard(rawRole: items.first.staff.role, items: items),
          ],
        ),
      ),
    );
  }
}

class _PolicyCard extends ConsumerWidget {
  final String rawRole;
  final List<_SalaryRosterItem> items;

  const _PolicyCard({required this.rawRole, required this.items});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configs = items
        .map((item) => item.config)
        .whereType<StaffSalaryConfig>()
        .toList();
    final unconfigured = items.length - configs.length;
    final status = determinePolicyStatus(configs, items.length);

    final (statusLabel, statusColor) = switch (status) {
      PolicyStatus.synchronized => ('Đã cài đủ', _kGreen),
      PolicyStatus.mixed =>
        unconfigured > 0
            ? ('Còn $unconfigured chưa cài', _kAmber)
            : ('Mức riêng', const Color(0xFF2563EB)),
      PolicyStatus.unconfigured => ('Chưa cài lương', _kOrange),
    };

    final needsAction = unconfigured > 0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: needsAction
              ? _kOrange.withValues(alpha: 0.35)
              : const Color(0xFFE3E5EF),
        ),
        boxShadow: [
          BoxShadow(
            color: _kNavy.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: (needsAction ? _kOrange : _kNavy).withValues(
                    alpha: 0.09,
                  ),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  _roleIcon(rawRole),
                  size: 20,
                  color: needsAction ? _kOrange : _kNavy,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _roleLabel(rawRole),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _kNavy,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${items.length} nhân viên · ${configs.length}/${items.length} đã cài',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.grey[600], fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    color: statusColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (status == PolicyStatus.synchronized && configs.isNotEmpty) ...[
            _RateSummaryStrip(config: configs.first),
          ] else if (status == PolicyStatus.mixed && configs.isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: _kSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _kBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    unconfigured > 0
                        ? 'Đã cài cho ${configs.length} người (${_modeLabel(configs.first.salaryMode)} · ${_primaryRateSummary(configs.first)}), còn $unconfigured người chưa cài.'
                        : 'Các nhân viên vị trí này đang có mức lương riêng khác nhau.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: _kNavy,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7ED),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFED7AA)),
              ),
              child: const Text(
                'Chưa thiết lập mức lương — bấm nút bên dưới để cài nhanh cho cả vị trí này.',
                style: TextStyle(
                  fontSize: 12,
                  color: Color(0xFF9A3412),
                  height: 1.35,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 42,
            child: needsAction
                ? FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _kNavy,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    icon: const Icon(Icons.tune_rounded, size: 17),
                    label: const Text(
                      'Thiết lập chính sách',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onPressed: () => _openPolicyEditor(context, ref),
                  )
                : OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kNavy,
                      side: const BorderSide(color: Color(0xFFCBD2E6)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: const Text(
                      'Thiết lập chính sách',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onPressed: () => _openPolicyEditor(context, ref),
                  ),
          ),
        ],
      ),
    );
  }

  void _openPolicyEditor(BuildContext context, WidgetRef ref) {
    _showResponsiveEditor(
      context,
      width: 600,
      builder: (isSidePanel) => _PolicyEditor(
        rawRole: rawRole,
        items: items,
        isSidePanel: isSidePanel,
        onSaved: () {
          ref.invalidate(staffSalaryConfigsProvider);
          ref.invalidate(_salaryRosterProvider);
        },
      ),
    );
  }
}

class _RateSummaryStrip extends StatelessWidget {
  final StaffSalaryConfig config;

  const _RateSummaryStrip({required this.config});

  @override
  Widget build(BuildContext context) {
    final details = _configDetailChips(config);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: _kSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: _kNavy.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _modeLabel(config.salaryMode),
                  style: const TextStyle(
                    color: _kNavy,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _primaryRateSummary(config),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _kNavy,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: details
                .map(
                  (d) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: _kBorder),
                    ),
                    child: Text(
                      d,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey[700],
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}

// ─── Tab 1: Theo nhân viên ───────────────────────────────────────────────────

class _EmployeeTabView extends StatefulWidget {
  final List<_SalaryRosterItem> items;
  final ValueChanged<_SalaryRosterItem> onEdit;

  const _EmployeeTabView({required this.items, required this.onEdit});

  @override
  State<_EmployeeTabView> createState() => _EmployeeTabViewState();
}

class _EmployeeTabViewState extends State<_EmployeeTabView> {
  final _search = TextEditingController();
  bool? _configured;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final staffOnly = widget.items.where((i) => !_isOwnerItem(i)).toList();
    final configuredCount = staffOnly.where((i) => i.config != null).length;
    final unconfiguredCount = staffOnly.length - configuredCount;

    final filtered = widget.items.where((item) {
      final isOwner = _isOwnerItem(item);
      if (_configured == true && item.config == null) return false;
      if (_configured == false && (item.config != null || isOwner)) {
        return false;
      }
      return query.isEmpty ||
          item.staff.name.toLowerCase().contains(query) ||
          _roleLabel(item.staff.role).toLowerCase().contains(query) ||
          item.staff.phone.contains(query);
    }).toList()
      ..sort((a, b) {
        final aOwner = _isOwnerItem(a);
        final bOwner = _isOwnerItem(b);
        if (aOwner != bOwner) return aOwner ? 1 : -1;
        final aUnconf = a.config == null;
        final bUnconf = b.config == null;
        if (aUnconf != bUnconf) return aUnconf ? -1 : 1;
        return a.staff.name.compareTo(b.staff.name);
      });

    final cards = filtered
        .map(
          (item) => _EmployeeSalaryCard(
            item: item,
            onTap: () => widget.onEdit(item),
          ),
        )
        .toList();

    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Column(
            children: [
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                onTapOutside: (_) =>
                    FocusManager.instance.primaryFocus?.unfocus(),
                decoration: InputDecoration(
                  hintText: 'Tìm tên, vị trí hoặc số điện thoại',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _search.clear();
                            setState(() {});
                          },
                          icon: const Icon(Icons.close, size: 18),
                        ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('Tất cả (${widget.items.length})'),
                      selected: _configured == null,
                      onSelected: (_) => setState(() => _configured = null),
                    ),
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('Chưa cấu hình ($unconfiguredCount)'),
                      selected: _configured == false,
                      onSelected: (_) => setState(() => _configured = false),
                    ),
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('Đã cấu hình ($configuredCount)'),
                      selected: _configured == true,
                      onSelected: (_) => setState(() => _configured = true),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: _kBorder),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    'Không tìm thấy nhân viên phù hợp.',
                    style: TextStyle(color: Colors.grey[600]),
                  ),
                )
              : _ResponsiveCardList(
                  cards: cards,
                  padding: EdgeInsets.fromLTRB(
                    16,
                    14,
                    16,
                    24 + MediaQuery.viewInsetsOf(context).bottom,
                  ),
                ),
        ),
      ],
    );
  }
}

class _EmployeeSalaryCard extends StatelessWidget {
  final _SalaryRosterItem item;
  final VoidCallback onTap;

  const _EmployeeSalaryCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final config = item.config;
    final isOwner = _isOwnerItem(item);
    final isMissing = config == null && !isOwner;

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border.all(
              color: isMissing
                  ? const Color(0xFFFDBA74)
                  : const Color(0xFFDDE2F3),
            ),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: isMissing
                    ? const Color(0xFFFFF0DA)
                    : _kNavy.withValues(alpha: 0.08),
                child: Text(
                  item.staff.name.isEmpty
                      ? '?'
                      : item.staff.name[0].toUpperCase(),
                  style: TextStyle(
                    color: isMissing ? _kOrange : _kNavy,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.staff.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                              color: _kNavy,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _kSurface,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _roleLabel(item.staff.role),
                            style: TextStyle(
                              color: Colors.grey[700],
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (config != null) ...[
                      Text(
                        '${_modeLabel(config.salaryMode)} · ${_primaryRateSummary(config)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _kGreen,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _configDetailChips(config).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.grey[600],
                          fontSize: 11,
                        ),
                      ),
                    ] else if (isOwner) ...[
                      Text(
                        'Chủ quán · Không bắt buộc cài lương',
                        style: TextStyle(
                          color: Colors.grey[600],
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ] else ...[
                      const Text(
                        'Chưa cài lương · Chạm để thiết lập',
                        style: TextStyle(
                          color: _kOrange,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded, color: Colors.grey),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Unified Form State & Shared Body ────────────────────────────────────────

class _SalaryFormControllers {
  final TextEditingController base;
  final TextEditingController hourly;
  final TextEditingController daily;
  final TextEditingController days;
  final TextEditingController otThreshold;
  final TextEditingController otMultiplier;
  final TextEditingController fixedBonus;
  final TextEditingController attendanceBonus;
  final TextEditingController allowance;
  final TextEditingController latePenalty;

  _SalaryFormControllers({StaffSalaryConfig? seed})
    : base = TextEditingController(
        text: (seed?.baseSalary ?? 0) > 0
            ? seed!.baseSalary.round().toString()
            : '0',
      ),
      hourly = TextEditingController(
        text: (seed?.hourlyRate ?? 0) > 0
            ? seed!.hourlyRate.round().toString()
            : '25000',
      ),
      daily = TextEditingController(
        text: (seed?.dailyRate ?? 0) > 0
            ? seed!.dailyRate.round().toString()
            : '0',
      ),
      days = TextEditingController(text: '${seed?.expectedDays ?? 26}'),
      otThreshold = TextEditingController(
        text: _formatDecimalClean(seed?.otThresholdHours ?? 8),
      ),
      otMultiplier = TextEditingController(
        text: _formatDecimalClean(seed?.otMultiplier ?? 1.5),
      ),
      fixedBonus = TextEditingController(
        text: (seed?.fixedBonus ?? 0).round().toString(),
      ),
      attendanceBonus = TextEditingController(
        text: (seed?.attendanceBonus ?? 0).round().toString(),
      ),
      allowance = TextEditingController(
        text: (seed?.fixedAllowance ?? 0).round().toString(),
      ),
      latePenalty = TextEditingController(
        text: (seed?.deductionPerLate ?? 50000).round().toString(),
      );

  List<TextEditingController> get all => [
    base,
    hourly,
    daily,
    days,
    otThreshold,
    otMultiplier,
    fixedBonus,
    attendanceBonus,
    allowance,
    latePenalty,
  ];

  double parseDouble(TextEditingController c, {double fallback = 0}) =>
      double.tryParse(c.text.trim().replaceAll(',', '.')) ?? fallback;

  int parseInt(TextEditingController c, {int fallback = 0}) =>
      int.tryParse(c.text.trim()) ?? fallback;

  String? validate(String mode) {
    final baseVal = parseDouble(base);
    final hourlyVal = parseDouble(hourly);
    final dailyVal = parseDouble(daily);
    final daysVal = parseInt(days);
    final otThreshVal = parseDouble(otThreshold);
    final otMulVal = parseDouble(otMultiplier);
    final lateVal = parseDouble(latePenalty, fallback: -1);

    if (mode == 'M1' && hourlyVal <= 0) {
      return 'Vui lòng nhập đơn giá giờ hợp lệ (> 0).';
    }
    if (mode == 'M2' && baseVal <= 0) {
      return 'Vui lòng nhập lương cố định mỗi tháng hợp lệ (> 0).';
    }
    if (mode == 'M3' && (baseVal <= 0 || hourlyVal <= 0)) {
      return 'Vui lòng nhập lương cố định tháng và đơn giá 1 giờ OT hợp lệ (> 0).';
    }
    if (mode == 'M4' && dailyVal <= 0) {
      return 'Vui lòng nhập đơn giá ngày công hợp lệ (> 0).';
    }
    if (mode == 'M5' && baseVal <= 0 && hourlyVal <= 0 && dailyVal <= 0) {
      return 'Chế độ Kết hợp cần ít nhất một thành phần lương lớn hơn 0.';
    }
    if (daysVal < 1 || daysVal > 31) {
      return 'Số ngày công chuẩn phải từ 1 đến 31 ngày.';
    }
    if (otThreshVal <= 0 || otThreshVal > 24) {
      return 'Ngưỡng bắt đầu OT phải lớn hơn 0 và không quá 24 giờ.';
    }
    if (otMulVal < 1 || otMulVal > 10) {
      return 'Hệ số OT phải từ 1 đến 10 (thường là 1.5 hoặc 2.0).';
    }
    if (lateVal < 0) {
      return 'Phạt đi muộn phải lớn hơn hoặc bằng 0.';
    }
    return null;
  }

  void dispose() {
    for (final c in all) {
      c.dispose();
    }
  }
}

class _SalaryFormBody extends StatefulWidget {
  final _SalaryFormControllers ctrls;
  final String mode;
  final ValueChanged<String> onModeChanged;
  final Widget? topSlot;

  const _SalaryFormBody({
    required this.ctrls,
    required this.mode,
    required this.onModeChanged,
    this.topSlot,
  });

  @override
  State<_SalaryFormBody> createState() => _SalaryFormBodyState();
}

class _SalaryFormBodyState extends State<_SalaryFormBody> {
  double _lastPositiveLatePenalty = 50000;

  @override
  void initState() {
    super.initState();
    final initialLate = widget.ctrls.parseDouble(widget.ctrls.latePenalty);
    if (initialLate > 0) _lastPositiveLatePenalty = initialLate;
    for (final c in widget.ctrls.all) {
      c.addListener(_onFieldChanged);
    }
  }

  @override
  void dispose() {
    for (final c in widget.ctrls.all) {
      c.removeListener(_onFieldChanged);
    }
    super.dispose();
  }

  void _onFieldChanged() {
    final currentLate = widget.ctrls.parseDouble(widget.ctrls.latePenalty);
    if (currentLate > 0) _lastPositiveLatePenalty = currentLate;
    if (mounted) setState(() {});
  }

  void _setControllerValue(TextEditingController c, String text) {
    c.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.mode;
    final meta = _modeMeta(mode);
    final ctrls = widget.ctrls;

    final otThresh = ctrls.parseDouble(ctrls.otThreshold);
    final otMul = ctrls.parseDouble(ctrls.otMultiplier);
    final extrasTotal =
        ctrls.parseDouble(ctrls.fixedBonus) +
        ctrls.parseDouble(ctrls.attendanceBonus) +
        ctrls.parseDouble(ctrls.allowance);
    final latePenalty = ctrls.parseDouble(ctrls.latePenalty);
    final lateEnabled = latePenalty > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.topSlot != null) ...[
          widget.topSlot!,
          const SizedBox(height: 14),
        ],

        // ── PHẦN CHÍNH: CÁCH TÍNH & MỨC LƯƠNG ──
        _FormCard(
          title: 'Cách tính & mức lương chính',
          hintTitle: 'Chọn cách tính lương cho quán',
          hintWhat:
              'Quyết định công thức máy dùng để tự động tính lương từ giờ chấm công của nhân viên.',
          hintGuide:
              '• Nhân viên bán thời gian / sinh viên → chọn "Theo giờ".\n'
              '• Nhân viên làm cố định cả tháng → chọn "Lương tháng" (hoặc "Tháng + OT" nếu muốn tự định giá 1 giờ tăng ca).\n'
              '• Trả công theo từng ngày đi làm → chọn "Theo ngày".',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _kSalaryModes.map((m) {
                  final selected = mode == m.code;
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    avatar: Icon(
                      m.icon,
                      size: 15,
                      color: selected ? Colors.white : _kNavy,
                    ),
                    label: Text(m.label),
                    selected: selected,
                    selectedColor: _kNavy,
                    backgroundColor: _kSurface,
                    labelStyle: TextStyle(
                      color: selected ? Colors.white : _kNavy,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                    showCheckmark: false,
                    side: BorderSide(
                      color: selected ? _kNavy : const Color(0xFFD5D9E8),
                    ),
                    onSelected: (_) => widget.onModeChanged(m.code),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F5FC),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(meta.icon, size: 15, color: _kNavy),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        meta.shortDesc,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: _kNavy,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 11),

              // Lương cố định tháng (M2, M3, M5)
              if (mode == 'M2' || mode == 'M3' || mode == 'M5') ...[
                _MoneyField(
                  ctrl: ctrls.base,
                  label: mode == 'M5'
                      ? 'Lương nền mỗi tháng (đ)'
                      : 'Lương cố định mỗi tháng (đ)',
                  hint: '7000000',
                  infoTitle: 'Lương cố định mỗi tháng',
                  infoWhat:
                      'Khoản lương cơ bản trả trọn 1 kỳ/tháng cho nhân viên full-time.',
                  infoGuide:
                      'Quán F&B phổ biến từ 5 – 10 triệu đ/tháng tùy vị trí (Phục vụ 5–7tr, Pha chế/Bếp 7–9tr, Quản lý 8–12tr).',
                  quickPresets: const [
                    ('5tr', '5000000'),
                    ('6tr', '6000000'),
                    ('7tr', '7000000'),
                    ('8tr', '8000000'),
                    ('10tr', '10000000'),
                  ],
                ),
                const SizedBox(height: 12),
              ],

              // Đơn giá giờ thường (M1, M5) hoặc Đơn giá 1 giờ OT (M3)
              if (mode == 'M1' || mode == 'M3' || mode == 'M5') ...[
                _MoneyField(
                  ctrl: ctrls.hourly,
                  label: mode == 'M3'
                      ? 'Đơn giá 1 giờ OT (đ/giờ)'
                      : 'Đơn giá giờ thường (đ/giờ)',
                  hint: mode == 'M3' ? '35000' : '25000',
                  infoTitle: mode == 'M3'
                      ? 'Đơn giá 1 giờ OT (Chế độ Tháng + OT)'
                      : 'Đơn giá giờ thường',
                  infoWhat: mode == 'M3'
                      ? 'Đơn giá cơ sở cho mỗi giờ tăng ca (trước khi nhân hệ số OT). Ở chế độ Tháng + OT, giờ làm bình thường đã nằm trong lương tháng.'
                      : 'Số tiền trả cho 1 giờ làm bình thường (chưa tính tăng ca OT).',
                  infoGuide: mode == 'M3'
                      ? 'Ví dụ: nhập 30.000đ và hệ số OT là 1.5 → mỗi giờ tăng ca nhân viên nhận 45.000đ.'
                      : 'Quán cà phê / ăn uống thường trả 20.000 – 35.000 đ/giờ cho nhân viên part-time.',
                  quickPresets: mode == 'M3'
                      ? const [
                          ('25k', '25000'),
                          ('30k', '30000'),
                          ('40k', '40000'),
                          ('50k', '50000'),
                        ]
                      : const [
                          ('20k', '20000'),
                          ('22k', '22000'),
                          ('25k', '25000'),
                          ('30k', '30000'),
                          ('35k', '35000'),
                        ],
                ),
                const SizedBox(height: 12),
              ],

              // Đơn giá ngày công (M4, M5)
              if (mode == 'M4' || mode == 'M5') ...[
                _MoneyField(
                  ctrl: ctrls.daily,
                  label: 'Đơn giá ngày công (đ/ngày)',
                  hint: '250000',
                  infoTitle: 'Đơn giá ngày công',
                  infoWhat:
                      'Số tiền trả cho 1 ngày nhân viên có chấm công đi làm thực tế.',
                  infoGuide:
                      'Quán thường để 200.000 – 350.000 đ/ngày (tương đương 8 giờ × 25–40k/giờ). Nghỉ ngày nào hệ thống tự không tính ngày đó.',
                  quickPresets: const [
                    ('200k', '200000'),
                    ('250k', '250000'),
                    ('300k', '300000'),
                    ('350k', '350000'),
                  ],
                ),
                const SizedBox(height: 12),
              ],

              // Số ngày công chuẩn (hiện trực tiếp ở M2/M3/M5 vì ảnh hưởng quy đổi OT; ở M1/M4 chuyển gọn vào mục Thưởng đủ công)
              if (mode == 'M2' || mode == 'M3' || mode == 'M5')
                _MoneyField(
                  ctrl: ctrls.days,
                  label: 'Số ngày công chuẩn / tháng',
                  hint: '26',
                  isInteger: true,
                  infoTitle: 'Số ngày công chuẩn trong kỳ',
                  infoWhat:
                      'Số ngày làm tiêu chuẩn của 1 tháng (dùng để quy đổi đơn giá 1 giờ OT = Lương tháng ÷ ngày công ÷ 8 và xét điều kiện Thưởng đủ ngày công).',
                  infoGuide:
                      'Đa số quán để 26 ngày (tức nghỉ 4 ngày/tháng). Nếu quán cho nghỉ 2 ngày/tháng thì nhập 28.',
                  quickPresets: const [
                    ('24 ngày', '24'),
                    ('26 ngày', '26'),
                    ('28 ngày', '28'),
                    ('30 ngày', '30'),
                  ],
                ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // ── HỘP VÍ DỤ TÍNH THỬ LIVE (Gọi đúng engine calculatePayroll!) ──
        _LiveSalaryPreviewCard(mode: mode, ctrls: ctrls),

        const SizedBox(height: 14),

        // ── PHẦN NÂNG CAO (THU GỌN GỌN GÀNG, CÓ TÓM TẮT & DẤU ! GỢI Ý) ──
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 8),
          child: Text(
            'TÙY CHỈNH NÂNG CAO (KHÔNG BẮT BUỘC)',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
              color: Colors.grey[600],
            ),
          ),
        ),

        // 1) Tăng ca (OT)
        _CollapsibleConfigCard(
          key: const ValueKey('section_ot_collapsible'),
          icon: Icons.more_time_rounded,
          title: 'Tăng ca (OT)',
          summary:
              'Sau ${_formatDecimalClean(otThresh > 0 ? otThresh : 8)}h/ca · ×${_formatDecimalClean(otMul > 0 ? otMul : 1.5)}',
          summaryColor: _kNavy,
          infoTitle: 'Quy tắc tính tăng ca (OT)',
          infoWhat:
              'Khi 1 ca làm việc kéo dài quá ngưỡng giờ quy định và được Quản lý/Chủ quán bấm duyệt OT, phần giờ vượt sẽ được nhân theo hệ số OT.',
          infoGuide:
              'Nếu không bấm duyệt OT trong Chấm công/Báo cáo lương thì giờ vượt ngưỡng sẽ không bị cộng nhầm tiền. Mặc định chuẩn là > 8 giờ/ca và nhân ×1.5.',
          children: [
            _MoneyField(
              ctrl: ctrls.otThreshold,
              label: 'Ngưỡng bắt đầu OT (giờ/ca)',
              hint: '8',
              isDecimal: true,
              infoTitle: 'Ngưỡng bắt đầu OT (giờ/ca)',
              infoWhat:
                  'Số giờ làm chuẩn trong 1 ca. Chỉ những giờ làm vượt quá mốc này mới được tính là giờ tăng ca (OT).',
              infoGuide:
                  'Ca full-time thường để 8 giờ. Nếu quán chia ca ngắn 4–5 giờ mà muốn tính OT sau ca thì nhập 4 hoặc 5.',
              quickPresets: const [
                ('4h', '4'),
                ('6h', '6'),
                ('8h', '8'),
                ('10h', '10'),
              ],
            ),
            const SizedBox(height: 12),
            _MoneyField(
              ctrl: ctrls.otMultiplier,
              label: 'Hệ số OT (ví dụ 1.5)',
              hint: '1.5',
              isDecimal: true,
              infoTitle: 'Hệ số nhân tăng ca (OT)',
              infoWhat:
                  'Mức nhân thêm cho mỗi giờ tăng ca so với đơn giá giờ bình thường.',
              infoGuide:
                  '• ×1.0: Trả đúng bằng giá giờ thường (không nhân thêm).\n'
                  '• ×1.5: Chuẩn ngày thường theo Luật Lao động.\n'
                  '• ×2.0: Cuối tuần / ca đặc biệt.\n'
                  'Có thể gõ dấu phẩy (1,5) hoặc dấu chấm (1.5).',
              quickPresets: const [
                ('1.0×', '1'),
                ('1.5×', '1.5'),
                ('2.0×', '2'),
              ],
            ),
          ],
        ),

        const SizedBox(height: 10),

        // 2) Thưởng & phụ cấp
        _CollapsibleConfigCard(
          key: const ValueKey('section_bonus_collapsible'),
          icon: Icons.card_giftcard_rounded,
          title: 'Thưởng & phụ cấp',
          summary: extrasTotal > 0
              ? '+${_formatVndCompact(extrasTotal)}/kỳ'
              : 'Chưa áp dụng',
          summaryColor: extrasTotal > 0 ? _kGreen : Colors.grey[600]!,
          infoTitle: 'Thưởng & phụ cấp mỗi kỳ lương',
          infoWhat:
              'Các khoản cộng thêm một lần vào mỗi kỳ lương (ăn ca, xăng xe, chuyên cần, thưởng trách nhiệm…).',
          infoGuide:
              'Không áp dụng mục nào thì giữ nguyên số 0 — bạn chỉ cần mở mục này khi quán có trợ cấp hoặc thưởng cố định hàng tháng.',
          children: [
            _MoneyField(
              ctrl: ctrls.fixedBonus,
              label: 'Thưởng cố định mỗi kỳ (đ)',
              hint: '0',
              infoTitle: 'Thưởng cố định mỗi kỳ',
              infoWhat:
                  'Khoản thưởng cộng đều mỗi kỳ lương (vd thưởng trách nhiệm quản lý, hoặc tự nhập tiền thưởng theo doanh số).',
              infoGuide: 'Để 0 nếu không áp dụng.',
            ),
            const SizedBox(height: 12),
            _MoneyField(
              ctrl: ctrls.attendanceBonus,
              label: 'Thưởng đủ ngày công (đ)',
              hint: '0',
              infoTitle: 'Thưởng chuyên cần (đủ ngày công)',
              infoWhat:
                  'Chỉ tự động cộng khi số ngày nhân viên đi làm thực tế trong kỳ lớn hơn hoặc bằng “Số ngày công chuẩn”.',
              infoGuide:
                  'Nhiều quán F&B thưởng 300.000 – 500.000 đ/tháng để khuyến khích nhân viên đi làm đều, không nghỉ ngang.',
              quickPresets: const [
                ('0đ', '0'),
                ('200k', '200000'),
                ('300k', '300000'),
                ('500k', '500000'),
              ],
            ),
            if (mode == 'M1' || mode == 'M4') ...[
              const SizedBox(height: 12),
              _MoneyField(
                ctrl: ctrls.days,
                label: 'Số ngày công chuẩn trong kỳ',
                hint: '26',
                isInteger: true,
                infoTitle: 'Số ngày công chuẩn (để xét thưởng)',
                infoWhat:
                    'Ở chế độ Theo giờ / Theo ngày, lương chính vẫn tính theo đúng giờ/ngày làm thực tế. Con số này chỉ dùng làm mốc để xét “Thưởng đủ ngày công” ở trên.',
                infoGuide:
                    'Nếu không cài Thưởng đủ ngày công (để 0đ) thì có thể giữ nguyên mặc định 26 ngày.',
              ),
            ],
            const SizedBox(height: 12),
            _MoneyField(
              ctrl: ctrls.allowance,
              label: 'Phụ cấp cố định mỗi kỳ (đ)',
              hint: '0',
              infoTitle: 'Phụ cấp cố định mỗi kỳ',
              infoWhat:
                  'Khoản hỗ trợ tiền ăn ca, xăng xe, gửi xe, điện thoại… cộng cố định vào mỗi kỳ lương.',
              infoGuide:
                  'Ví dụ: hỗ trợ ăn/gửi xe 300.000 – 500.000 đ/tháng. Để 0 nếu quán bao ăn tại chỗ hoặc không phụ cấp.',
              quickPresets: const [
                ('0đ', '0'),
                ('300k', '300000'),
                ('500k', '500000'),
              ],
            ),
          ],
        ),

        const SizedBox(height: 10),

        // 3) Phạt đi muộn
        _CollapsibleConfigCard(
          key: const ValueKey('section_late_collapsible'),
          icon: Icons.timer_off_outlined,
          title: 'Khấu trừ đi muộn',
          summary: lateEnabled
              ? '−${_formatVndCompact(latePenalty)}/lần'
              : 'Không trừ',
          summaryColor: lateEnabled ? _kAmber : Colors.grey[600]!,
          infoTitle: 'Khấu trừ khi chấm công đi muộn',
          infoWhat:
              'Số tiền tự động trừ vào phiếu lương mỗi khi hệ thống Chấm công ghi nhận nhân viên vào ca trễ giờ quy định.',
          infoGuide:
              'Nếu quán chỉ nhắc nhở chứ không phạt tiền, chỉ cần gạt tắt công tắc bên dưới (tự đặt về 0đ).',
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Áp dụng trừ tiền khi đi muộn',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _kNavy,
                    ),
                  ),
                ),
                Switch.adaptive(
                  value: lateEnabled,
                  activeTrackColor: _kNavy,
                  onChanged: (enabled) {
                    if (enabled) {
                      _setControllerValue(
                        ctrls.latePenalty,
                        _lastPositiveLatePenalty.round().toString(),
                      );
                    } else {
                      _setControllerValue(ctrls.latePenalty, '0');
                    }
                  },
                ),
              ],
            ),
            if (lateEnabled) ...[
              const SizedBox(height: 8),
              _MoneyField(
                ctrl: ctrls.latePenalty,
                label: 'Khấu trừ đi muộn (đ/lần)',
                hint: '50000',
                textInputAction: TextInputAction.done,
                infoTitle: 'Mức trừ mỗi lần đi muộn',
                infoWhat:
                    'Số tiền trừ cho từng lần đi muộn đã được xác nhận trong kỳ lương.',
                infoGuide:
                    'Quán F&B thường cài 20.000 – 50.000 đ/lần tùy nội quy quán.',
                quickPresets: const [
                  ('20k', '20000'),
                  ('30k', '30000'),
                  ('50k', '50000'),
                  ('100k', '100000'),
                ],
              ),
            ],
          ],
        ),
      ],
    );
  }
}

// ─── Live Preview Card (Uses Real calculatePayroll Engine!) ──────────────────

class _LiveSalaryPreviewCard extends StatelessWidget {
  final String mode;
  final _SalaryFormControllers ctrls;

  const _LiveSalaryPreviewCard({required this.mode, required this.ctrls});

  @override
  Widget build(BuildContext context) {
    final base = ctrls.parseDouble(ctrls.base);
    final hourly = ctrls.parseDouble(ctrls.hourly);
    final daily = ctrls.parseDouble(ctrls.daily);
    final days = ctrls.parseInt(ctrls.days, fallback: 26).clamp(1, 31);
    final otThresh = ctrls.parseDouble(ctrls.otThreshold, fallback: 8);
    final otMul = ctrls.parseDouble(ctrls.otMultiplier, fallback: 1.5);
    final latePen = ctrls.parseDouble(ctrls.latePenalty);
    final fixedBonus = ctrls.parseDouble(ctrls.fixedBonus);
    final attBonus = ctrls.parseDouble(ctrls.attendanceBonus);
    final allowance = ctrls.parseDouble(ctrls.allowance);

    final sampleCfg = StaffSalaryConfig(
      id: 'preview',
      storeId: 'preview',
      userId: 'preview',
      staffName: 'Mẫu',
      role: '',
      salaryMode: mode,
      baseSalary: base,
      hourlyRate: hourly,
      dailyRate: daily,
      expectedDays: days,
      deductionPerLate: latePen,
      otThresholdHours: otThresh > 0 ? otThresh : 8,
      otMultiplier: otMul >= 1 ? otMul : 1.5,
      fixedBonus: fixedBonus,
      attendanceBonus: attBonus,
      fixedAllowance: allowance,
    );

    final extrasFull = calculateConfiguredPeriodExtras(
      config: sampleCfg,
      workedDays: days,
    );
    final extraSum = extrasFull.bonus + extrasFull.allowance;

    // Tính mẫu 1 giờ OT đã duyệt bằng chính engine calculatePayroll
    final otSample = calculatePayroll(
      PayrollInput(
        userId: 'preview',
        staffName: 'Mẫu',
        salaryMode: mode,
        baseSalary: base,
        hourlyRate: hourly,
        dailyRate: daily,
        expectedDays: days,
        totalHours: (otThresh > 0 ? otThresh : 8) + 1,
        overtimeHours: 1,
        workDays: 1,
        absentDays: 0,
        lateCount: 0,
        deductionPerLate: latePen,
        deductionPerAbsent: 0,
        bonusRevenue: 0,
        bonusManual: 0,
        deductionManual: 0,
        otMultiplier: otMul >= 1 ? otMul : 1.5,
      ),
    );

    // Tính mẫu 1 tháng đủ ngày công chuẩn
    final monthSample = calculatePayroll(
      PayrollInput(
        userId: 'preview',
        staffName: 'Mẫu',
        salaryMode: mode,
        baseSalary: base,
        hourlyRate: hourly,
        dailyRate: daily,
        expectedDays: days,
        totalHours: days * (otThresh > 0 ? otThresh : 8),
        overtimeHours: 0,
        workDays: days.toDouble(),
        absentDays: 0,
        lateCount: 0,
        deductionPerLate: latePen,
        deductionPerAbsent: 0,
        bonusRevenue: 0,
        bonusManual: extrasFull.bonus,
        deductionManual: 0,
        otMultiplier: otMul >= 1 ? otMul : 1.5,
      ),
    );
    final monthTotalWithAllowance = monthSample.netPay + extrasFull.allowance;

    final safeThresh = otThresh > 0 ? otThresh : 8.0;
    final lines = <(String, String)>[];

    if (mode == 'M1') {
      final oneShiftTotal = otSample.regularPay + otSample.overtimePay;
      lines.add((
        '1 ca ${_formatDecimalClean(safeThresh + 1)}h (${_formatDecimalClean(safeThresh)}h thường + 1h OT)',
        _formatVndFull(oneShiftTotal),
      ));
      lines.add((
        'Mỗi 1 giờ OT (×${_formatDecimalClean(otMul)})',
        _formatVndFull(otSample.overtimePay),
      ));
    } else if (mode == 'M2' || mode == 'M3') {
      lines.add((
        'Đủ $days công/tháng${extraSum > 0 ? ' (gồm thưởng/PC)' : ''}',
        _formatVndFull(monthTotalWithAllowance),
      ));
      lines.add((
        'Mỗi 1 giờ OT (×${_formatDecimalClean(otMul)})',
        _formatVndFull(otSample.overtimePay),
      ));
    } else if (mode == 'M4') {
      lines.add((
        'Đi làm đủ $days ngày${extraSum > 0 ? ' (gồm thưởng/PC)' : ''}',
        _formatVndFull(monthTotalWithAllowance),
      ));
      lines.add((
        'Mỗi 1 giờ OT (×${_formatDecimalClean(otMul)})',
        _formatVndFull(otSample.overtimePay),
      ));
    } else {
      lines.add((
        'Ước tính 1 kỳ ($days ngày × ${_formatDecimalClean(safeThresh)}h)',
        _formatVndFull(monthTotalWithAllowance),
      ));
      lines.add((
        'Mỗi 1 giờ OT (×${_formatDecimalClean(otMul)})',
        _formatVndFull(otSample.overtimePay),
      ));
    }

    return Container(
      key: const ValueKey('salary_live_preview_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F4FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC7D7FE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.calculate_outlined, size: 17, color: _kNavy),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Ví dụ tính thử',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _kNavy,
                  ),
                ),
              ),
              const _InfoHintButton(
                title: 'Ví dụ tính thử tự động',
                what:
                    'Khung này tính trực tiếp bằng đúng công thức lập bảng lương để anh/chị kiểm tra nhanh xem mức tiền ra có đúng ý chưa.',
                guide:
                    'Thử đổi mức lương, hệ số OT hoặc thưởng/phụ cấp — số tiền tính thử sẽ cập nhật ngay lập tức.',
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < lines.length; i++) ...[
            if (i > 0) const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    lines[i].$1,
                    style: const TextStyle(fontSize: 12, color: _kNavy),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  lines[i].$2,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _kNavy,
                  ),
                ),
              ],
            ),
          ],
          if (latePen > 0) ...[
            const SizedBox(height: 6),
            Text(
              '• Đi muộn 1 lần trừ ${_formatVndFull(latePen)}.',
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey[700],
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Policy Editor (Tab Theo vị trí) ─────────────────────────────────────────

class _PolicyEditor extends StatefulWidget {
  final String rawRole;
  final List<_SalaryRosterItem> items;
  final bool isSidePanel;
  final VoidCallback onSaved;

  const _PolicyEditor({
    required this.rawRole,
    required this.items,
    required this.isSidePanel,
    required this.onSaved,
  });

  @override
  State<_PolicyEditor> createState() => _PolicyEditorState();
}

class _PolicyEditorState extends State<_PolicyEditor> {
  late final _SalaryFormControllers _ctrls;
  late String _mode;
  late PolicyApplyScope _scope;
  bool _saving = false;
  String? _errorMsg;

  int get _unconfiguredCount =>
      widget.items.where((item) => item.config == null).length;

  int get _configuredCount => widget.items.length - _unconfiguredCount;

  @override
  void initState() {
    super.initState();
    final configs = widget.items
        .map((item) => item.config)
        .whereType<StaffSalaryConfig>()
        .toList();
    final seed = configs.isEmpty ? null : configs.first;
    _mode = seed?.salaryMode ?? 'M1';
    _ctrls = _SalaryFormControllers(seed: seed);
    // Nếu tất cả nhân viên của vị trí này ĐÃ cài hết → mặc định cập nhật tất cả (tránh báo lỗi 0 người cần áp dụng!)
    _scope = _unconfiguredCount == 0
        ? PolicyApplyScope.all
        : PolicyApplyScope.unconfiguredOnly;
  }

  @override
  void dispose() {
    _ctrls.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _errorMsg = null);

    final err = _ctrls.validate(_mode);
    if (err != null) {
      setState(() => _errorMsg = err);
      return;
    }

    final targets = selectPolicyTargets(
      items: widget.items,
      isConfigured: (item) => item.config != null,
      scope: _scope,
    );
    if (targets.isEmpty) {
      setState(() => _errorMsg = 'Không có nhân viên nào cần áp dụng.');
      return;
    }

    setState(() => _saving = true);
    try {
      await StaffSalaryConfigRepo.upsertMany(
        configs: targets
            .map(
              (item) => StaffSalaryConfig(
                id: item.config?.id ?? '',
                storeId: item.config?.storeId ?? '',
                userId: item.staff.userId,
                staffName: item.staff.name,
                role: widget.rawRole,
                salaryMode: _mode,
                baseSalary: _ctrls.parseDouble(_ctrls.base),
                hourlyRate: _ctrls.parseDouble(_ctrls.hourly),
                dailyRate: _ctrls.parseDouble(_ctrls.daily),
                expectedDays: _ctrls.parseInt(_ctrls.days, fallback: 26),
                deductionPerLate: _ctrls.parseDouble(_ctrls.latePenalty),
                otThresholdHours: _ctrls.parseDouble(
                  _ctrls.otThreshold,
                  fallback: 8,
                ),
                otMultiplier: _ctrls.parseDouble(
                  _ctrls.otMultiplier,
                  fallback: 1.5,
                ),
                fixedBonus: _ctrls.parseDouble(_ctrls.fixedBonus),
                attendanceBonus: _ctrls.parseDouble(_ctrls.attendanceBonus),
                fixedAllowance: _ctrls.parseDouble(_ctrls.allowance),
              ),
            )
            .toList(),
        roleName: widget.rawRole,
        scope: _scope.name,
      );
      if (!mounted) return;
      widget.onSaved();
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã áp dụng mức lương cho ${targets.length} nhân viên.',
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMsg = 'Không thể lưu chính sách. Vui lòng thử lại.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildScopeSlot() {
    final unconfigured = _unconfiguredCount;
    final configured = _configuredCount;
    final total = widget.items.length;

    // Chỉ hiện lựa chọn 2 nhánh khi trong vị trí thực sự có CẢ người đã cài lẫn chưa cài
    if (configured > 0 && unconfigured > 0) {
      return _FormCard(
        title: 'Áp dụng cho ai?',
        hintTitle: 'Phạm vi áp dụng theo vị trí',
        hintWhat:
            'Cho phép chọn chỉ cài cho nhân viên chưa có lương hay cập nhật lại mức lương chung cho cả nhóm.',
        hintGuide:
            '• Chọn "Chưa cài ($unconfigured)" để giữ nguyên mức lương riêng của $configured người đã cài trước đó.\n'
            '• Chọn "Tất cả ($total)" nếu muốn đồng bộ lại 1 mức lương chung cho cả vị trí.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<PolicyApplyScope>(
              segments: [
                ButtonSegment(
                  value: PolicyApplyScope.unconfiguredOnly,
                  label: Text('Chưa cài ($unconfigured)'),
                ),
                ButtonSegment(
                  value: PolicyApplyScope.all,
                  label: Text('Tất cả ($total)'),
                ),
              ],
              selected: {_scope},
              onSelectionChanged: (v) => setState(() => _scope = v.first),
            ),
            const SizedBox(height: 8),
            Text(
              _scope == PolicyApplyScope.all
                  ? '⚠ Sẽ ghi đè thiết lập riêng của $configured người đã cài.'
                  : '✓ An toàn — chỉ bổ sung cho $unconfigured người chưa cài.',
              style: TextStyle(
                color: _scope == PolicyApplyScope.all ? Colors.red : _kGreen,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    // Toàn bộ chưa cài HOẶC toàn bộ đã cài → 1 dải thông tin rõ ràng, không gây bẫy
    final isUpdatingAll = unconfigured == 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: isUpdatingAll
            ? const Color(0xFFEFF6FF)
            : const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isUpdatingAll
              ? const Color(0xFFBFDBFE)
              : const Color(0xFFA7F3D0),
        ),
      ),
      child: Row(
        children: [
          Icon(
            isUpdatingAll
                ? Icons.groups_rounded
                : Icons.check_circle_outline_rounded,
            size: 18,
            color: isUpdatingAll ? const Color(0xFF1D4ED8) : _kGreen,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              isUpdatingAll
                  ? 'Đang chỉnh mức lương chung cho cả $total nhân viên ${_roleLabel(widget.rawRole)}.'
                  : 'Sẽ áp dụng mức lương này cho $total nhân viên ${_roleLabel(widget.rawRole)} chưa cài.',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: isUpdatingAll ? const Color(0xFF1E3A8A) : _kGreen,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final targetCount = _scope == PolicyApplyScope.all
        ? widget.items.length
        : _unconfiguredCount;
    final buttonText = _unconfiguredCount == 0
        ? 'Cập nhật cho cả nhóm ($targetCount)'
        : _scope == PolicyApplyScope.all
        ? 'Ghi đè & áp dụng cho tất cả'
        : 'Áp dụng cho người chưa cấu hình';

    return _SalaryEditorShell(
      isSidePanel: widget.isSidePanel,
      title: 'Chính sách · ${_roleLabel(widget.rawRole)}',
      subtitle: 'Thiết lập nhanh mức lương chung cho vị trí này',
      errorMessage: _errorMsg,
      onClearError: () => setState(() => _errorMsg = null),
      children: [
        _SalaryFormBody(
          ctrls: _ctrls,
          mode: _mode,
          onModeChanged: (next) => setState(() => _mode = next),
          topSlot: _buildScopeSlot(),
        ),
      ],
      footerButton: ElevatedButton.icon(
        onPressed: _saving ? null : _save,
        icon: _saving
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2,
                ),
              )
            : const Icon(Icons.save_outlined, size: 19),
        label: Text(
          buttonText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: _kNavy,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}

// ─── Employee Edit Sheet (Tab Theo nhân viên — DÙNG CHUNG 1 FORM THỐNG NHẤT!) ─

class _EditSheet extends ConsumerStatefulWidget {
  final StaffSalaryConfig? existing;
  final StaffMember? initialStaff;
  final bool isSidePanel;
  final VoidCallback onSaved;

  const _EditSheet({
    this.existing,
    this.initialStaff,
    required this.isSidePanel,
    required this.onSaved,
  });

  @override
  ConsumerState<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends ConsumerState<_EditSheet> {
  late final _SalaryFormControllers _ctrls;
  late String _mode;
  bool _saving = false;
  String? _errorMsg;

  List<_StaffOption> _staffOptions = [];
  _StaffOption? _selectedStaff;
  bool _loadingStaff = false;
  String? _staffListError;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _mode = e?.salaryMode ?? 'M1';
    _ctrls = _SalaryFormControllers(seed: e);

    if (e != null) {
      _selectedStaff = _StaffOption(
        id: e.userId,
        name: e.staffName,
        role: e.role,
      );
    } else if (widget.initialStaff != null) {
      final staff = widget.initialStaff!;
      _selectedStaff = _StaffOption(
        id: staff.userId,
        name: staff.name,
        role: staff.role,
      );
    } else {
      _loadStaffList();
    }
  }

  Future<void> _loadStaffList() async {
    setState(() {
      _loadingStaff = true;
      _staffListError = null;
    });
    try {
      final info = await StoreAuthService.getStoreInfo();
      final storeId = info['store_id']?.toString();
      if (storeId == null) throw Exception('Không tìm thấy store_id.');
      final rows = await Supabase.instance.client
          .from('store_members')
          .select('user_id, role, user_accounts(display_name)')
          .eq('store_id', storeId)
          .neq('role', 'owner');
      final List<dynamic> rowsList = rows;
      final opts = rowsList.map((r) {
        final ua = r['user_accounts'] as Map?;
        final rawRole = r['role'] as String? ?? '';
        return _StaffOption(
          id: r['user_id'] as String,
          name: ua?['display_name'] as String? ?? 'Không tên',
          role: rawRole,
        );
      }).toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      if (mounted) {
        setState(() => _staffOptions = opts);
      }
    } catch (e) {
      debugPrint('[SalaryConfig] _loadStaffList error: $e');
      if (mounted) {
        setState(() => _staffListError = 'Không thể tải danh sách nhân viên.');
      }
    } finally {
      if (mounted) setState(() => _loadingStaff = false);
    }
  }

  @override
  void dispose() {
    _ctrls.dispose();
    super.dispose();
  }

  Widget _buildStaffSlot() {
    final staff = _selectedStaff;
    if (staff != null) {
      return Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _kBorder),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: _kNavy.withValues(alpha: 0.09),
              child: Text(
                staff.name.isEmpty ? '?' : staff.name[0].toUpperCase(),
                style: const TextStyle(
                  color: _kNavy,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    staff.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: _kNavy,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Vị trí: ${_roleLabel(staff.role)}',
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: _kSurface,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Thiết lập riêng',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: _kNavy,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_loadingStaff) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_staffListError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_staffListError!, style: const TextStyle(color: Colors.red)),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _loadStaffList, child: const Text('Thử lại')),
        ],
      );
    }

    return _FormCard(
      title: 'Chọn nhân viên',
      child: InputDecorator(
        decoration: const InputDecoration(
          labelText: 'Nhân viên',
          border: OutlineInputBorder(),
          isDense: true,
          prefixIcon: Icon(Icons.person_outline),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<_StaffOption>(
            value: _staffOptions.any((o) => o.id == _selectedStaff?.id)
                ? _staffOptions.firstWhere((o) => o.id == _selectedStaff!.id)
                : null,
            hint: const Text('Chọn nhân viên từ danh sách'),
            isExpanded: true,
            isDense: true,
            items: _staffOptions
                .map(
                  (s) => DropdownMenuItem(
                    value: s,
                    child: Text(
                      s.role.isEmpty
                          ? s.name
                          : '${s.name} · ${_roleLabel(s.role)}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (s) => setState(() => _selectedStaff = s),
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _errorMsg = null);

    final staff = _selectedStaff;
    if (staff == null) {
      setState(() => _errorMsg = 'Vui lòng chọn nhân viên.');
      return;
    }

    final err = _ctrls.validate(_mode);
    if (err != null) {
      setState(() => _errorMsg = err);
      return;
    }

    final permsAsync = ref.read(userActionPermsProvider);
    final canManage = permsAsync.maybeWhen(
      data: (d) => d.contains('tinhluong.manage_config'),
      orElse: () => false,
    );
    if (!canManage) {
      setState(() => _errorMsg = '❌ Bạn không có quyền quản lý cấu hình lương.');
      return;
    }

    setState(() => _saving = true);
    try {
      await StaffSalaryConfigRepo.upsert(
        userId: staff.id,
        staffName: staff.name,
        role: staff.role.trim(),
        salaryMode: _mode,
        baseSalary: _ctrls.parseDouble(_ctrls.base),
        hourlyRate: _ctrls.parseDouble(_ctrls.hourly),
        dailyRate: _ctrls.parseDouble(_ctrls.daily),
        expectedDays: _ctrls.parseInt(_ctrls.days, fallback: 26),
        deductionPerLate: _ctrls.parseDouble(_ctrls.latePenalty),
        otThresholdHours: _ctrls.parseDouble(_ctrls.otThreshold, fallback: 8),
        otMultiplier: _ctrls.parseDouble(_ctrls.otMultiplier, fallback: 1.5),
        fixedBonus: _ctrls.parseDouble(_ctrls.fixedBonus),
        attendanceBonus: _ctrls.parseDouble(_ctrls.attendanceBonus),
        fixedAllowance: _ctrls.parseDouble(_ctrls.allowance),
      );
      if (mounted) {
        widget.onSaved();
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Đã lưu cấu hình lương ✅')),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorMsg = 'Không thể lưu cấu hình. Vui lòng thử lại.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = _selectedStaff != null
        ? '${_selectedStaff!.name}${_selectedStaff!.role.isEmpty ? '' : ' · ${_roleLabel(_selectedStaff!.role)}'}'
        : 'Tinh chỉnh mức lương riêng cho từng nhân viên';

    return _SalaryEditorShell(
      isSidePanel: widget.isSidePanel,
      title: widget.existing == null
          ? 'Thêm cấu hình lương'
          : 'Chỉnh cấu hình lương',
      subtitle: subtitle,
      errorMessage: _errorMsg,
      onClearError: () => setState(() => _errorMsg = null),
      children: [
        _SalaryFormBody(
          ctrls: _ctrls,
          mode: _mode,
          onModeChanged: (next) => setState(() => _mode = next),
          topSlot: _buildStaffSlot(),
        ),
      ],
      footerButton: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: _kNavy,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: _saving ? null : _save,
        icon: _saving
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2,
                ),
              )
            : const Icon(Icons.save_outlined, size: 19),
        label: const Text(
          'Lưu cấu hình',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
      ),
    );
  }
}

// ─── Shared Responsive Editor Shell (Keyboard Safe + Dismissible!) ───────────

class _SalaryEditorShell extends StatefulWidget {
  final bool isSidePanel;
  final String title;
  final String subtitle;
  final String? errorMessage;
  final VoidCallback? onClearError;
  final List<Widget> children;
  final Widget footerButton;

  const _SalaryEditorShell({
    required this.isSidePanel,
    required this.title,
    required this.subtitle,
    required this.children,
    required this.footerButton,
    this.errorMessage,
    this.onClearError,
  });

  @override
  State<_SalaryEditorShell> createState() => _SalaryEditorShellState();
}

class _SalaryEditorShellState extends State<_SalaryEditorShell> {
  bool _hasInputFocus = false;

  @override
  void initState() {
    super.initState();
    _hasInputFocus = _readInputFocus();
    FocusManager.instance.addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_handleFocusChange);
    super.dispose();
  }

  bool _readInputFocus() {
    final focus = FocusManager.instance.primaryFocus;
    return focus != null && focus is! FocusScopeNode;
  }

  void _handleFocusChange() {
    final next = _readInputFocus();
    if (!mounted || next == _hasInputFocus) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hasInputFocus != next) {
          setState(() => _hasInputFocus = next);
        }
      });
    } else {
      setState(() => _hasInputFocus = next);
    }
  }

  void _dismissKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final kbHeight = MediaQuery.viewInsetsOf(context).bottom;
    final platform = Theme.of(context).platform;
    final isTouchPlatform =
        platform == TargetPlatform.iOS || platform == TargetPlatform.android;
    final showKeyboardBar = kbHeight > 0 || (isTouchPlatform && _hasInputFocus);

    final body = Material(
      color: _kSurface,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _dismissKeyboard,
        child: SafeArea(
          top: widget.isSidePanel,
          bottom: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: kbHeight),
            child: Column(
              children: [
                Container(
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(bottom: BorderSide(color: _kBorder)),
                  ),
                  padding: const EdgeInsets.fromLTRB(18, 13, 8, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _kNavy,
                                fontSize: 17.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.grey[600],
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextFieldTapRegion(
                        child: IconButton(
                          tooltip: 'Đóng',
                          onPressed: () {
                            _dismissKeyboard();
                            Navigator.pop(context);
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.errorMessage != null)
                  Container(
                    width: double.infinity,
                    color: const Color(0xFFFEF2F2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          color: Color(0xFFDC2626),
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.errorMessage!,
                            style: const TextStyle(
                              color: Color(0xFFB91C1C),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (widget.onClearError != null)
                          IconButton(
                            tooltip: 'Ẩn thông báo',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            onPressed: widget.onClearError,
                            icon: const Icon(
                              Icons.close,
                              size: 16,
                              color: Color(0xFFB91C1C),
                            ),
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  child: FocusTraversalGroup(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: widget.children,
                      ),
                    ),
                  ),
                ),
                if (showKeyboardBar)
                  TextFieldTapRegion(
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: const BoxDecoration(
                        color: Color(0xFFF1F3F9),
                        border: Border(
                          top: BorderSide(color: Color(0xFFDDE2F3)),
                        ),
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Ô trước',
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                FocusScope.of(context).previousFocus(),
                            icon: const Icon(
                              Icons.keyboard_arrow_up_rounded,
                              color: _kNavy,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Ô tiếp theo',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => FocusScope.of(context).nextFocus(),
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              color: _kNavy,
                            ),
                          ),
                          const Spacer(),
                          FilledButton.icon(
                            key: const ValueKey('salary_keyboard_done_btn'),
                            style: FilledButton.styleFrom(
                              backgroundColor: _kNavy,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              minimumSize: const Size(0, 34),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: _dismissKeyboard,
                            icon: const Icon(
                              Icons.keyboard_hide_rounded,
                              size: 17,
                            ),
                            label: const Text(
                              'Xong',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                TextFieldTapRegion(
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(top: BorderSide(color: _kBorder)),
                    ),
                    child: SafeArea(
                      top: false,
                      bottom: kbHeight == 0,
                      child: Padding(
                        padding: kbHeight > 0
                            ? const EdgeInsets.fromLTRB(16, 8, 16, 8)
                            : const EdgeInsets.fromLTRB(16, 12, 16, 14),
                        child: SizedBox(
                          width: double.infinity,
                          height: kbHeight > 0 ? 44 : 48,
                          child: widget.footerButton,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (widget.isSidePanel) {
      return DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: _kBorder)),
          boxShadow: [
            BoxShadow(
              color: Color(0x1F000000),
              blurRadius: 20,
              offset: Offset(-4, 0),
            ),
          ],
        ),
        child: body,
      );
    }

    return FractionallySizedBox(
      heightFactor: kbHeight > 0 ? 1.0 : 0.96,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: body,
      ),
    );
  }
}

// ─── Reusable UX Building Blocks (Cards, Collapsible Sections, ! Info Hints) ─

class _FormCard extends StatelessWidget {
  final String title;
  final String? hintTitle;
  final String? hintWhat;
  final String? hintGuide;
  final Widget child;

  const _FormCard({
    required this.title,
    required this.child,
    this.hintTitle,
    this.hintWhat,
    this.hintGuide,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: _kNavy,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (hintTitle != null && hintWhat != null && hintGuide != null)
                _InfoHintButton(
                  title: hintTitle!,
                  what: hintWhat!,
                  guide: hintGuide!,
                ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _CollapsibleConfigCard extends StatefulWidget {
  final IconData icon;
  final String title;
  final String summary;
  final Color summaryColor;
  final String infoTitle;
  final String infoWhat;
  final String infoGuide;
  final List<Widget> children;

  const _CollapsibleConfigCard({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.summaryColor,
    required this.infoTitle,
    required this.infoWhat,
    required this.infoGuide,
    required this.children,
  });

  @override
  State<_CollapsibleConfigCard> createState() => _CollapsibleConfigCardState();
}

class _CollapsibleConfigCardState extends State<_CollapsibleConfigCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                children: [
                  Icon(widget.icon, size: 19, color: _kNavy),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: _kNavy,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            _InfoHintButton(
                              title: widget.infoTitle,
                              what: widget.infoWhat,
                              guide: widget.infoGuide,
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: widget.summaryColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: Colors.grey[600],
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1, color: _kBorder),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.children,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Nút dấu chấm than `!` gợi ý kế bên các thông số: mở hướng dẫn "Cái này là gì?" & "Nên chỉnh thế nào?"
class _InfoHintButton extends StatelessWidget {
  final String title;
  final String what;
  final String guide;

  const _InfoHintButton({
    required this.title,
    required this.what,
    required this.guide,
  });

  void _showHint(BuildContext context) {
    FocusManager.instance.primaryFocus?.unfocus();
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: _kOrange.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.priority_high_rounded,
                size: 18,
                color: _kOrange,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: _kNavy,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          'Cái này là gì?',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: _kNavy,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          what,
          style: TextStyle(
            fontSize: 13.5,
            color: Colors.grey[800],
            height: 1.45,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF8F0),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFED7AA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.lightbulb_outline_rounded, size: 16, color: _kOrange),
                  SizedBox(width: 6),
                  Text(
                    'Gợi ý nên chỉnh',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF9A3412),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                guide,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF7C2D12),
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 44,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _kNavy,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'Đã hiểu',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );

    if (MediaQuery.sizeOf(context).width >= 600) {
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(padding: const EdgeInsets.all(20), child: content),
          ),
        ),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
          child: content,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return TextFieldTapRegion(
      child: Tooltip(
        message: 'Giải thích: $title',
        child: InkWell(
          onTap: () => _showHint(context),
          borderRadius: BorderRadius.circular(999),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Container(
              width: 21,
              height: 21,
              decoration: BoxDecoration(
                color: _kOrange.withValues(alpha: 0.13),
                shape: BoxShape.circle,
                border: Border.all(color: _kOrange.withValues(alpha: 0.45)),
              ),
              child: const Center(
                child: Icon(
                  Icons.priority_high_rounded,
                  size: 13,
                  color: _kOrange,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Numeric Field with Quick Presets, Comma Normalization & ! Hint ──────────

class _DecimalCommaToDotFormatter extends TextInputFormatter {
  const _DecimalCommaToDotFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final normalized = newValue.text.replaceAll(',', '.');
    final buf = StringBuffer();
    var hasDot = false;
    for (var i = 0; i < normalized.length; i++) {
      final code = normalized.codeUnitAt(i);
      if (code >= 48 && code <= 57) {
        buf.writeCharCode(code);
      } else if (code == 46 && !hasDot) {
        hasDot = true;
        buf.write('.');
      }
    }
    final result = buf.toString();
    final delta = newValue.text.length - result.length;
    final offset = (newValue.selection.baseOffset - delta).clamp(
      0,
      result.length,
    );
    return TextEditingValue(
      text: result,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}

class _MoneyField extends StatefulWidget {
  final TextEditingController ctrl;
  final String label;
  final String? hint;
  final bool isInteger;
  final bool isDecimal;
  final TextInputAction textInputAction;
  final String? infoTitle;
  final String? infoWhat;
  final String? infoGuide;
  final List<(String, String)> quickPresets;

  const _MoneyField({
    required this.ctrl,
    required this.label,
    this.hint,
    this.isInteger = false,
    this.isDecimal = false,
    this.textInputAction = TextInputAction.next,
    this.infoTitle,
    this.infoWhat,
    this.infoGuide,
    this.quickPresets = const [],
  });

  @override
  State<_MoneyField> createState() => _MoneyFieldState();
}

class _MoneyFieldState extends State<_MoneyField> {
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_focusNode.hasFocus && widget.ctrl.text.trim() == '0') {
      widget.ctrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.ctrl.text.length,
      );
    }
    setState(() {});
  }

  String? _moneyPreview(String raw) {
    if (widget.isInteger || widget.isDecimal) return null;
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed < 1000) return null;
    return '= ${_formatGroupedDigits(parsed)} đ';
  }

  @override
  Widget build(BuildContext context) {
    final hasInfo =
        widget.infoTitle != null &&
        widget.infoWhat != null &&
        widget.infoGuide != null;

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.ctrl,
      builder: (context, value, _) {
        final showClear = _focusNode.hasFocus && value.text.isNotEmpty;
        final preview = _moneyPreview(value.text);
        final currentText = value.text.trim();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.label,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _kNavy,
                    ),
                  ),
                ),
                if (hasInfo)
                  _InfoHintButton(
                    title: widget.infoTitle!,
                    what: widget.infoWhat!,
                    guide: widget.infoGuide!,
                  ),
              ],
            ),
            const SizedBox(height: 5),
            TextField(
              controller: widget.ctrl,
              focusNode: _focusNode,
              keyboardType: widget.isDecimal
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : const TextInputType.numberWithOptions(decimal: false),
              textInputAction: widget.textInputAction,
              inputFormatters: widget.isDecimal
                  ? const [_DecimalCommaToDotFormatter()]
                  : [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: _kNavy,
              ),
              onTap: () {
                if (widget.ctrl.text.trim() == '0') {
                  widget.ctrl.selection = TextSelection(
                    baseOffset: 0,
                    extentOffset: widget.ctrl.text.length,
                  );
                }
              },
              onSubmitted: (_) {
                if (widget.textInputAction == TextInputAction.done) {
                  FocusManager.instance.primaryFocus?.unfocus();
                } else {
                  FocusScope.of(context).nextFocus();
                }
              },
              onTapOutside: (_) =>
                  FocusManager.instance.primaryFocus?.unfocus(),
              decoration: InputDecoration(
                hintText: widget.hint ?? widget.label,
                floatingLabelBehavior: FloatingLabelBehavior.never,
                helperText: preview,
                helperStyle: TextStyle(
                  color: Colors.grey[600],
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
                filled: true,
                fillColor: _kSurface,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(11),
                  borderSide: const BorderSide(color: Color(0xFFD5D9E8)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(11),
                  borderSide: const BorderSide(color: _kNavy, width: 1.5),
                ),
                isDense: true,
                suffixIcon: showClear
                    ? TextFieldTapRegion(
                        child: IconButton(
                          tooltip: 'Xoá số',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            widget.ctrl.clear();
                            _focusNode.requestFocus();
                          },
                          icon: const Icon(
                            Icons.cancel_rounded,
                            size: 18,
                            color: Colors.grey,
                          ),
                        ),
                      )
                    : null,
              ),
            ),
            if (widget.quickPresets.isNotEmpty) ...[
              const SizedBox(height: 6),
              TextFieldTapRegion(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: widget.quickPresets.map((preset) {
                    final selected = currentText == preset.$2;
                    return InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        widget.ctrl.value = TextEditingValue(
                          text: preset.$2,
                          selection: TextSelection.collapsed(
                            offset: preset.$2.length,
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? _kOrange.withValues(alpha: 0.14)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: selected
                                ? _kOrange
                                : const Color(0xFFDDE2F0),
                          ),
                        ),
                        child: Text(
                          preset.$1,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: selected ? _kOrange : _kNavy,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.error_outline, size: 48, color: Colors.red),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        SizedBox(
          height: 44,
          child: ElevatedButton(
            onPressed: onRetry,
            child: const Text('Thử lại'),
          ),
        ),
      ],
    ),
  );
}

class _StaffOption {
  final String id;
  final String name;
  final String role;
  const _StaffOption({
    required this.id,
    required this.name,
    required this.role,
  });

  @override
  bool operator ==(Object other) => other is _StaffOption && other.id == id;
  @override
  int get hashCode => id.hashCode;
}
