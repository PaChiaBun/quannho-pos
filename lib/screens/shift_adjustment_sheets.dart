// lib/screens/shift_adjustment_sheets.dart
// Hộp điều chỉnh thời gian ca (cộng/trừ phút, sửa giờ vào/ra, chốt hộ, thêm ca bù)
// và khối hiển thị lịch sử điều chỉnh minh bạch cho cả Quản lý & Nhân viên.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../core/services/staff_service.dart';
import '../core/utils/money_formatter.dart' show fmtVnd;
import '../core/utils/shift_schedule_utils.dart';
import '../modules/tinhluong/repository/staff_salary_config_repository.dart';
import '../modules/tinhluong/repository/tinhluong_repository.dart';
import '../shared/widgets/fnb_time_picker_sheet.dart';

const _kNavy = Color(0xFF1C2151);
const _kMuted = Color(0xFF7B746C);
const _kGreen = Color(0xFF16A34A);
const _kRed = Color(0xFFDC2626);
const _kBlue = Color(0xFF0284C7);
const _kOrange = Color(0xFFEA580C);
const _kBorder = Color(0xFFE5E7EB);

/// Khối hiển thị lịch sử điều chỉnh minh bạch cho một ca làm việc.
/// Dùng chung cho Nhân viên (Chấm công + Lương của tôi) và Chủ quán / Quản lý.
class ShiftAdjustmentTimeline extends StatelessWidget {
  final ShiftRecord shift;
  final List<ShiftAdjustmentLog> logs;
  final bool loading;

  const ShiftAdjustmentTimeline({
    super.key,
    required this.shift,
    required this.logs,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    final hasLegacyInfo =
        logs.isEmpty &&
        (shift.timeAdjustmentMinutes != 0 ||
            (shift.overrideReason != null &&
                shift.overrideReason!.trim().isNotEmpty) ||
            (shift.lastAdjustmentReason != null &&
                shift.lastAdjustmentReason!.trim().isNotEmpty) ||
            (shift.isOtApproved &&
                shift.otReason != null &&
                shift.otReason!.trim().isNotEmpty));

    if (!loading && logs.isEmpty && !hasLegacyInfo) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.history_edu_rounded,
                size: 16,
                color: _kNavy,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Lịch sử điều chỉnh minh bạch',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: _kNavy,
                  ),
                ),
              ),
              if (logs.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _kNavy.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${logs.length} lượt',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: _kNavy,
                    ),
                  ),
                ),
            ],
          ),
          if (loading) ...[
            const SizedBox(height: 10),
            const Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: _kNavy),
              ),
            ),
          ] else if (logs.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...logs.map((log) => _AdjustmentLogTile(log: log)),
          ] else if (hasLegacyInfo) ...[
            const SizedBox(height: 8),
            if (shift.timeAdjustmentMinutes != 0 ||
                (shift.lastAdjustmentReason ?? shift.overrideReason) != null)
              _LegacyAdjustmentRow(
                title: shift.timeAdjustmentMinutes != 0
                    ? 'Điều chỉnh ${shift.adjustmentMinutesLabel}'
                    : 'Điều chỉnh ca làm việc',
                actor: shift.lastAdjustedByName ?? shift.overrideBy ?? 'Quản lý',
                reason:
                    (shift.lastAdjustmentReason ?? shift.overrideReason ?? '')
                        .trim(),
                color: shift.timeAdjustmentMinutes < 0 ? _kRed : _kBlue,
              ),
            if (shift.isOtApproved &&
                shift.otReason != null &&
                shift.otReason!.trim().isNotEmpty)
              _LegacyAdjustmentRow(
                title: 'Duyệt tăng ca (OT)',
                actor: shift.otApprovedBy ?? 'Quản lý',
                reason: shift.otReason!.trim(),
                color: _kGreen,
              ),
          ],
        ],
      ),
    );
  }
}

class _AdjustmentLogTile extends StatelessWidget {
  final ShiftAdjustmentLog log;
  const _AdjustmentLogTile({required this.log});

  Color get _badgeColor {
    if (log.actionType == 'add_remove_minutes') {
      return log.deltaMinutes >= 0 ? _kGreen : _kRed;
    }
    switch (log.actionType) {
      case 'approve_ot':
      case 'waive_late':
        return _kGreen;
      case 'edit_clock_time':
      case 'close_shift_manual':
      case 'override_forgot':
        return _kBlue;
      case 'create_manual_shift':
        return _kNavy;
      default:
        return _kOrange;
    }
  }

  String? get _timeDiffSummary {
    final fmt = DateFormat('HH:mm');
    final parts = <String>[];
    if (log.deltaMinutes != 0) {
      parts.add(
        'Thời gian: ${ShiftRecord.formatMinutesDelta(log.deltaMinutes)}',
      );
    }
    final inChanged =
        log.oldClockIn != null &&
        log.newClockIn != null &&
        log.oldClockIn != log.newClockIn;
    final outChanged =
        log.newClockOut != null && log.oldClockOut != log.newClockOut;
    if (log.actionType == 'create_manual_shift' &&
        log.newClockIn != null &&
        log.newClockOut != null) {
      parts.add(
        'Ca bù: ${fmt.format(log.newClockIn!)} → ${fmt.format(log.newClockOut!)}',
      );
    } else {
      if (inChanged) {
        parts.add(
          'Vào: ${fmt.format(log.oldClockIn!)} → ${fmt.format(log.newClockIn!)}',
        );
      }
      if (outChanged) {
        final oldOutStr = log.oldClockOut != null
            ? fmt.format(log.oldClockOut!)
            : 'Chưa chốt';
        parts.add('Ra: $oldOutStr → ${fmt.format(log.newClockOut!)}');
      }
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final c = _badgeColor;
    final atStr = DateFormat('HH:mm dd/MM').format(log.createdAt);
    final diff = _timeDiffSummary;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: c.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  log.actionLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: c,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                atStr,
                style: const TextStyle(fontSize: 10, color: _kMuted),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            'Bởi: ${log.adjustedByName}',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: _kNavy,
            ),
          ),
          if (diff != null) ...[
            const SizedBox(height: 2),
            Text(
              diff,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: c,
              ),
            ),
          ],
          if (log.reason.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Text(
                'Lý do: ${log.reason.trim()}',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF78350F),
                  height: 1.35,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LegacyAdjustmentRow extends StatelessWidget {
  final String title;
  final String actor;
  final String reason;
  final Color color;

  const _LegacyAdjustmentRow({
    required this.title,
    required this.actor,
    required this.reason,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$title · $actor',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          if (reason.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              'Lý do: $reason',
              style: const TextStyle(fontSize: 11.5, color: _kNavy),
            ),
          ],
        ],
      ),
    );
  }
}

/// Mở bottom sheet cho Chủ quán / Quản lý cộng/trừ thời gian hoặc sửa giờ vào/ra ca.
/// Trả về `true` nếu lưu thành công.
Future<bool> showAdjustShiftTimeSheet({
  required BuildContext context,
  required String storeId,
  required ShiftRecord shift,
  required String actorName,
  StaffSalaryConfig? salaryConfig,
  int initialTab = 0, // 0 = Cộng/trừ phút, 1 = Sửa giờ vào/ra
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _AdjustShiftTimeSheet(
      storeId: storeId,
      shift: shift,
      actorName: actorName,
      salaryConfig: salaryConfig,
      initialTab: initialTab,
    ),
  );
  return result == true;
}

class _AdjustShiftTimeSheet extends StatefulWidget {
  final String storeId;
  final ShiftRecord shift;
  final String actorName;
  final StaffSalaryConfig? salaryConfig;
  final int initialTab;

  const _AdjustShiftTimeSheet({
    required this.storeId,
    required this.shift,
    required this.actorName,
    this.salaryConfig,
    this.initialTab = 0,
  });

  @override
  State<_AdjustShiftTimeSheet> createState() => _AdjustShiftTimeSheetState();
}

class _AdjustShiftTimeSheetState extends State<_AdjustShiftTimeSheet> {
  late int _mode; // 0 = Cộng/trừ phút, 1 = Sửa giờ vào/ra
  int _deltaMinutes = 30;
  final _customMinCtrl = TextEditingController(text: '30');
  bool _isSubtract = false;

  late DateTime _clockIn;
  late DateTime? _clockOut;
  bool _closeNowEnabled = false;
  bool _nextDay = false;
  late bool _waiveLate;

  final _reasonCtrl = TextEditingController();
  bool _saving = false;
  String? _errorText;

  static const _quickDeltas = [-60, -30, -15, 15, 30, 60];

  @override
  void initState() {
    super.initState();
    _mode = widget.initialTab;
    _clockIn = widget.shift.clockIn.toLocal();
    _clockOut = widget.shift.clockOut?.toLocal();
    if (_clockOut == null) {
      // Nếu mở trực tiếp tab sửa giờ trên ca đang mở thì bật sẵn chốt ca hộ
      _closeNowEnabled = _mode == 1;
    } else {
      _nextDay =
          _clockOut!.year != _clockIn.year ||
          _clockOut!.month != _clockIn.month ||
          _clockOut!.day != _clockIn.day;
    }
    _waiveLate = widget.shift.lateWaived;
  }

  @override
  void dispose() {
    _customMinCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  void _setDelta(int minutes) {
    setState(() {
      _deltaMinutes = minutes;
      _isSubtract = minutes < 0;
      _customMinCtrl.text = minutes.abs().toString();
      _errorText = null;
    });
  }

  void _onCustomMinChanged(String raw) {
    final parsed = int.tryParse(raw.trim());
    setState(() {
      if (parsed == null || parsed <= 0) {
        _deltaMinutes = 0;
      } else {
        final clamped = parsed.clamp(1, 720);
        _deltaMinutes = _isSubtract ? -clamped : clamped;
      }
      _errorText = null;
    });
  }

  DateTime? get _effectiveNewClockOut {
    if (_mode == 0) return widget.shift.clockOut?.toLocal();
    if (_clockOut != null) return _clockOut;
    if (_closeNowEnabled) {
      final now = DateTime.now();
      return now.isAfter(_clockIn)
          ? now
          : _clockIn.add(const Duration(hours: 1));
    }
    return null;
  }

  ShiftRecord _previewShift() {
    if (_mode == 0) {
      return widget.shift.copyWith(
        timeAdjustmentMinutes:
            widget.shift.timeAdjustmentMinutes + _deltaMinutes,
        lateWaived: _waiveLate,
      );
    }
    return widget.shift.copyWith(
      clockIn: _clockIn,
      clockOut: _effectiveNewClockOut,
      lateWaived: _waiveLate,
      isManagerOverridden: true,
      isForgotClockout: false,
    );
  }

  String? _validateBeforeSave() {
    if (_reasonCtrl.text.trim().isEmpty) {
      return 'Vui lòng nhập lý do điều chỉnh (hiển thị cho nhân viên).';
    }
    if (_mode == 0) {
      if (_deltaMinutes == 0 && _waiveLate == widget.shift.lateWaived) {
        return 'Vui lòng chọn số phút cộng hoặc trừ.';
      }
      if (!widget.shift.isOpen) {
        final rawMins = widget.shift.clockOut!
            .difference(widget.shift.clockIn)
            .inMinutes;
        final total =
            rawMins + widget.shift.timeAdjustmentMinutes + _deltaMinutes;
        if (total < 0) {
          return 'Không thể trừ quá tổng thời gian làm của ca này.';
        }
        if (total > 24 * 60) {
          return 'Tổng thời gian sau điều chỉnh không thể vượt quá 24 giờ.';
        }
      }
    } else {
      final out = _effectiveNewClockOut;
      if (out != null) {
        if (!out.isAfter(_clockIn)) {
          return 'Giờ ra ca phải sau giờ vào ca.';
        }
        final rawMins = out.difference(_clockIn).inMinutes;
        if (rawMins > 24 * 60) {
          return 'Thời lượng ca không được vượt quá 24 giờ.';
        }
      }
    }
    return null;
  }

  Future<void> _submit() async {
    final err = _validateBeforeSave();
    if (err != null) {
      setState(() => _errorText = err);
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    final bool? waiveParam =
        widget.shift.isLate ? _waiveLate : null;

    final res = await StaffService.adjustShift(
      storeId: widget.storeId,
      shiftId: widget.shift.id,
      reason: _reasonCtrl.text.trim(),
      deltaMinutes: _mode == 0 ? _deltaMinutes : 0,
      newClockIn: _mode == 1 ? _clockIn : null,
      newClockOut: _mode == 1 ? _effectiveNewClockOut : null,
      waiveLate: waiveParam,
      clearForgot: true,
      actorName: widget.actorName,
    );

    if (!mounted) return;
    if (res.ok) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _saving = false;
        _errorText = res.error ?? 'Không thể lưu điều chỉnh ca.';
      });
    }
  }

  List<String> get _reasonSuggestions {
    if (_mode == 0) {
      if (_deltaMinutes < 0) {
        return const [
          'Ra ngoài việc riêng trong ca',
          'Nghỉ giữa ca không tính lương',
          'Bấm vào ca sớm nhưng chưa làm',
        ];
      }
      return const [
        'Hỗ trợ dọn quán sau ca',
        'Đông khách làm thêm giờ',
        'Bù thời gian quên bấm vào ca sớm',
      ];
    }
    return const [
      'Nhân viên quên bấm ra ca',
      'Nhân viên quên bấm vào ca đúng giờ',
      'Lỗi mạng/điện thoại khi chấm công',
    ];
  }

  @override
  Widget build(BuildContext context) {
    final beforeCalc = TinhLuongRepository.calculateSingleShiftEarnings(
      shift: widget.shift,
      config: widget.salaryConfig,
      includeRunningShift: true,
    );
    final preview = _previewShift();
    final afterCalc = TinhLuongRepository.calculateSingleShiftEarnings(
      shift: preview,
      config: widget.salaryConfig,
      includeRunningShift: true,
    );
    final beforeMins = widget.shift.billableMinutes;
    final afterMins = preview.billableMinutes;
    final moneyDiff = afterCalc.netPay - beforeCalc.netPay;

    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _kNavy.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.edit_calendar_rounded,
                      color: _kNavy,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Chỉnh sửa ca · ${widget.shift.userName}',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: _kNavy,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Ngày ${DateFormat('dd/MM/yyyy').format(widget.shift.clockIn.toLocal())} · '
                          '${DateFormat('HH:mm').format(widget.shift.clockIn.toLocal())} → '
                          '${widget.shift.clockOut != null ? DateFormat('HH:mm').format(widget.shift.clockOut!.toLocal()) : "Đang làm"}',
                          style: const TextStyle(fontSize: 12, color: _kMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // 2 tab chế độ chỉnh
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    _ModeTabBtn(
                      label: '± Cộng / Trừ phút',
                      selected: _mode == 0,
                      onTap: () => setState(() {
                        _mode = 0;
                        _errorText = null;
                      }),
                    ),
                    _ModeTabBtn(
                      label: widget.shift.isOpen
                          ? 'Chốt ca / Sửa giờ'
                          : 'Sửa giờ Vào / Ra',
                      selected: _mode == 1,
                      onTap: () => setState(() {
                        _mode = 1;
                        if (widget.shift.isOpen && _clockOut == null) {
                          _closeNowEnabled = true;
                          _clockOut = DateTime.now().isAfter(_clockIn)
                              ? DateTime.now()
                              : _clockIn.add(const Duration(hours: 1));
                        }
                        _errorText = null;
                      }),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              if (_mode == 0) ...[
                const Text(
                  'Chọn nhanh thời gian cộng hoặc trừ:',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _kNavy,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _quickDeltas.map((d) {
                    final selected = _deltaMinutes == d;
                    final isNeg = d < 0;
                    final color = isNeg ? _kRed : _kGreen;
                    return ChoiceChip(
                      label: Text(
                        ShiftRecord.formatMinutesDelta(d),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                          color: selected ? Colors.white : color,
                        ),
                      ),
                      selected: selected,
                      selectedColor: color,
                      backgroundColor: color.withValues(alpha: 0.08),
                      side: BorderSide(color: color.withValues(alpha: 0.35)),
                      onSelected: (_) => _setDelta(d),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: false, label: Text('Cộng (+)')),
                        ButtonSegment(value: true, label: Text('Trừ (−)')),
                      ],
                      selected: {_isSubtract},
                      onSelectionChanged: (s) {
                        setState(() {
                          _isSubtract = s.first;
                          final absVal =
                              int.tryParse(_customMinCtrl.text.trim()) ?? 0;
                          _deltaMinutes = _isSubtract ? -absVal : absVal;
                          _errorText = null;
                        });
                      },
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _customMinCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: _onCustomMinChanged,
                        decoration: InputDecoration(
                          labelText: 'Số phút',
                          suffixText: 'phút',
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (widget.shift.timeAdjustmentMinutes != 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Ca này trước đó đã được điều chỉnh ${widget.shift.adjustmentMinutesLabel}. Số phút mới sẽ cộng dồn vào ca.',
                    style: const TextStyle(fontSize: 11, color: _kMuted),
                  ),
                ],
              ] else ...[
                // Tab 2: Sửa giờ vào / ra ca
                _TimeEditTile(
                  label: 'Giờ vào ca',
                  value: DateFormat('HH:mm · dd/MM/yyyy').format(_clockIn),
                  color: _kNavy,
                  onTap: () async {
                    final picked = await showFnbTimePicker(
                      context: context,
                      initialTime: TimeOfDay(
                        hour: _clockIn.hour,
                        minute: _clockIn.minute,
                      ),
                      title: 'Giờ vào ca thực tế',
                      accentColor: _kNavy,
                    );
                    if (picked != null && mounted) {
                      setState(() {
                        _clockIn = DateTime(
                          _clockIn.year,
                          _clockIn.month,
                          _clockIn.day,
                          picked.hour,
                          picked.minute,
                        );
                        _errorText = null;
                      });
                    }
                  },
                ),
                const SizedBox(height: 10),
                if (widget.shift.isOpen)
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      'Chốt ca hộ ngay (ghi giờ ra ca)',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: _kNavy,
                      ),
                    ),
                    value: _closeNowEnabled,
                    onChanged: (v) {
                      setState(() {
                        _closeNowEnabled = v;
                        if (v && _clockOut == null) {
                          final now = DateTime.now();
                          _clockOut = now.isAfter(_clockIn)
                              ? now
                              : _clockIn.add(const Duration(hours: 1));
                        }
                        if (!v) _clockOut = null;
                      });
                    },
                  ),
                if (!widget.shift.isOpen || _closeNowEnabled) ...[
                  _TimeEditTile(
                    label: 'Giờ ra ca',
                    value: _clockOut != null
                        ? DateFormat('HH:mm · dd/MM/yyyy').format(_clockOut!)
                        : 'Chưa chốt',
                    color: _kBlue,
                    onTap: () async {
                      final cur =
                          _clockOut ?? _clockIn.add(const Duration(hours: 8));
                      final picked = await showFnbTimePicker(
                        context: context,
                        initialTime: TimeOfDay(
                          hour: cur.hour,
                          minute: cur.minute,
                        ),
                        title: 'Giờ ra ca thực tế',
                        isEndPicker: true,
                        referenceStartTime: TimeOfDay(
                          hour: _clockIn.hour,
                          minute: _clockIn.minute,
                        ),
                        accentColor: _kBlue,
                      );
                      if (picked != null && mounted) {
                        setState(() {
                          var candidate = DateTime(
                            _clockIn.year,
                            _clockIn.month,
                            _clockIn.day,
                            picked.hour,
                            picked.minute,
                          );
                          if (!candidate.isAfter(_clockIn)) {
                            candidate = candidate.add(const Duration(days: 1));
                            _nextDay = true;
                          } else if (_nextDay) {
                            candidate = candidate.add(const Duration(days: 1));
                          }
                          _clockOut = candidate;
                          _errorText = null;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      ChoiceChip(
                        label: const Text(
                          'Cùng ngày',
                          style: TextStyle(fontSize: 11.5),
                        ),
                        selected: !_nextDay,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) {
                          if (_clockOut == null) return;
                          setState(() {
                            _nextDay = false;
                            _clockOut = DateTime(
                              _clockIn.year,
                              _clockIn.month,
                              _clockIn.day,
                              _clockOut!.hour,
                              _clockOut!.minute,
                            );
                          });
                        },
                      ),
                      const SizedBox(width: 6),
                      ChoiceChip(
                        label: const Text(
                          'Hôm sau (+1 ngày)',
                          style: TextStyle(fontSize: 11.5),
                        ),
                        selected: _nextDay,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) {
                          if (_clockOut == null) return;
                          setState(() {
                            _nextDay = true;
                            final nextD = DateTime(
                              _clockIn.year,
                              _clockIn.month,
                              _clockIn.day,
                            ).add(const Duration(days: 1));
                            _clockOut = DateTime(
                              nextD.year,
                              nextD.month,
                              nextD.day,
                              _clockOut!.hour,
                              _clockOut!.minute,
                            );
                          });
                        },
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 4),
                const Text(
                  'Giờ chấm gốc của nhân viên luôn được lưu giữ để đối chiếu minh bạch.',
                  style: TextStyle(fontSize: 11, color: _kMuted),
                ),
              ],

              if (widget.shift.isLate) ...[
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    'Miễn phạt đi muộn (${widget.shift.lateMinutes > 0 ? "${widget.shift.lateMinutes}p" : "ca này"})',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _kNavy,
                    ),
                  ),
                  value: _waiveLate,
                  onChanged: (v) => setState(() => _waiveLate = v),
                ),
              ],

              const SizedBox(height: 12),

              // Xem trước kết quả giờ + tiền ca
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F9FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _kBlue.withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'XEM TRƯỚC SAU ĐIỀU CHỈNH',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: _kBlue,
                        letterSpacing: 0.4,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Thời gian tính công:',
                            style: TextStyle(fontSize: 12, color: _kNavy),
                          ),
                        ),
                        Text(
                          '${formatShiftDuration(beforeMins)} → ${formatShiftDuration(afterMins)}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: _kNavy,
                          ),
                        ),
                      ],
                    ),
                    if (widget.salaryConfig != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Tiền ca tạm tính:',
                              style: TextStyle(fontSize: 12, color: _kNavy),
                            ),
                          ),
                          Text(
                            '${fmtVnd(beforeCalc.netPay)} → ${fmtVnd(afterCalc.netPay)}',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w900,
                              color: moneyDiff >= 0 ? _kGreen : _kRed,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // Lý do bắt buộc (hiển thị với nhân viên)
              const Text(
                'Lý do điều chỉnh (bắt buộc — nhân viên sẽ thấy lý do này):',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _kNavy,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _reasonSuggestions.map((s) {
                  return ActionChip(
                    label: Text(s, style: const TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        _reasonCtrl.text = s;
                        _errorText = null;
                      });
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _reasonCtrl,
                maxLines: 2,
                onChanged: (_) {
                  if (_errorText != null) setState(() => _errorText = null);
                },
                decoration: InputDecoration(
                  hintText: 'Nhập lý do cụ thể (vd: Hỗ trợ dọn kho thêm 30p)...',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _kBorder),
                  ),
                ),
              ),

              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _kRed.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _kRed.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    _errorText!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: _kRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 16),
              SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _saving ? null : _submit,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_rounded, size: 20),
                  label: Text(
                    _saving ? 'Đang lưu...' : 'Lưu điều chỉnh & ghi nhật ký',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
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

/// Mở bottom sheet tạo ca bù thủ công (khi nhân viên đi làm nhưng quên chấm công).
Future<bool> showCreateManualShiftSheet({
  required BuildContext context,
  required String storeId,
  required String actorName,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _CreateManualShiftSheet(
      storeId: storeId,
      actorName: actorName,
    ),
  );
  return result == true;
}

class _CreateManualShiftSheet extends StatefulWidget {
  final String storeId;
  final String actorName;

  const _CreateManualShiftSheet({
    required this.storeId,
    required this.actorName,
  });

  @override
  State<_CreateManualShiftSheet> createState() =>
      _CreateManualShiftSheetState();
}

class _CreateManualShiftSheetState extends State<_CreateManualShiftSheet> {
  List<StaffMember> _staff = [];
  bool _loadingStaff = true;
  StaffMember? _selectedStaff;

  DateTime _workDate = DateTime.now();
  TimeOfDay _startTime = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 16, minute: 0);
  bool _nextDay = false;

  final _reasonCtrl = TextEditingController();
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _loadStaff();
  }

  Future<void> _loadStaff() async {
    final list = await StaffService.getStaffList(widget.storeId);
    if (!mounted) return;
    setState(() {
      _staff = list;
      _loadingStaff = false;
      if (list.isNotEmpty) _selectedStaff = list.first;
    });
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  DateTime get _clockIn => DateTime(
    _workDate.year,
    _workDate.month,
    _workDate.day,
    _startTime.hour,
    _startTime.minute,
  );

  DateTime get _clockOut {
    final base = DateTime(
      _workDate.year,
      _workDate.month,
      _workDate.day,
      _endTime.hour,
      _endTime.minute,
    );
    return _nextDay ? base.add(const Duration(days: 1)) : base;
  }

  Future<void> _submit() async {
    if (_selectedStaff == null) {
      setState(() => _errorText = 'Vui lòng chọn nhân viên.');
      return;
    }
    if (!_clockOut.isAfter(_clockIn)) {
      setState(() => _errorText = 'Giờ ra ca phải sau giờ vào ca.');
      return;
    }
    if (_reasonCtrl.text.trim().isEmpty) {
      setState(() => _errorText = 'Vui lòng nhập lý do tạo ca bù.');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    final res = await StaffService.createManualShift(
      storeId: widget.storeId,
      userId: _selectedStaff!.userId,
      clockIn: _clockIn,
      clockOut: _clockOut,
      reason: _reasonCtrl.text.trim(),
      actorName: widget.actorName,
    );

    if (!mounted) return;
    if (res.ok) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _saving = false;
        _errorText = res.error ?? 'Không thể tạo ca bù.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final durMins = _clockOut.difference(_clockIn).inMinutes;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
              const SizedBox(height: 14),
              Row(
                children: [
                  const Icon(Icons.add_task_rounded, color: _kNavy, size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Thêm ca bù cho nhân viên',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _kNavy,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_loadingStaff)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _kNavy,
                    ),
                  ),
                )
              else
                DropdownButtonFormField<StaffMember>(
                  initialValue: _selectedStaff,
                  decoration: InputDecoration(
                    labelText: 'Nhân viên',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    isDense: true,
                  ),
                  items: _staff
                      .map(
                        (s) => DropdownMenuItem(
                          value: s,
                          child: Text(
                            '${s.name} (${s.role})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _selectedStaff = v),
                ),
              const SizedBox(height: 10),
              _TimeEditTile(
                label: 'Ngày làm việc',
                value: DateFormat('dd/MM/yyyy').format(_workDate),
                color: _kNavy,
                icon: Icons.calendar_today_rounded,
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _workDate,
                    firstDate: DateTime.now().subtract(
                      const Duration(days: 90),
                    ),
                    lastDate: DateTime.now(),
                  );
                  if (picked != null && mounted) {
                    setState(() => _workDate = picked);
                  }
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _TimeEditTile(
                      label: 'Vào ca',
                      value:
                          '${_startTime.hour.toString().padLeft(2, '0')}:${_startTime.minute.toString().padLeft(2, '0')}',
                      color: _kNavy,
                      onTap: () async {
                        final p = await showFnbTimePicker(
                          context: context,
                          initialTime: _startTime,
                          title: 'Giờ vào ca',
                          accentColor: _kNavy,
                        );
                        if (p != null && mounted) {
                          setState(() => _startTime = p);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _TimeEditTile(
                      label: 'Ra ca',
                      value:
                          '${_endTime.hour.toString().padLeft(2, '0')}:${_endTime.minute.toString().padLeft(2, '0')}${_nextDay ? " (+1N)" : ""}',
                      color: _kBlue,
                      onTap: () async {
                        final p = await showFnbTimePicker(
                          context: context,
                          initialTime: _endTime,
                          title: 'Giờ ra ca',
                          isEndPicker: true,
                          referenceStartTime: _startTime,
                          accentColor: _kBlue,
                        );
                        if (p != null && mounted) {
                          setState(() {
                            _endTime = p;
                            final startM =
                                _startTime.hour * 60 + _startTime.minute;
                            final endM = p.hour * 60 + p.minute;
                            _nextDay = endM <= startM;
                          });
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                durMins > 0
                    ? 'Thời lượng ca bù: ${formatShiftDuration(durMins)}'
                    : '⚠️ Giờ ra ca phải sau giờ vào ca',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: durMins > 0 ? _kGreen : _kRed,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Lý do tạo ca bù (bắt buộc — nhân viên sẽ thấy lý do này):',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _kNavy,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: const [
                  'Quên bấm vào ca',
                  'Quên mang điện thoại',
                  'Lỗi mạng không chấm công được',
                ].map((s) {
                  return ActionChip(
                    label: Text(s, style: const TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        _reasonCtrl.text = s;
                        _errorText = null;
                      });
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _reasonCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  hintText: 'Nhập lý do tạo ca bù...',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorText!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: _kRed,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _saving || _loadingStaff ? null : _submit,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.add_circle_outline_rounded, size: 20),
                  label: Text(
                    _saving ? 'Đang tạo...' : 'Tạo ca bù & ghi nhật ký',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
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

class _ModeTabBtn extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ModeTabBtn({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? _kNavy : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : _kMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _TimeEditTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final IconData icon;
  final VoidCallback onTap;

  const _TimeEditTile({
    required this.label,
    required this.value,
    required this.color,
    this.icon = Icons.schedule_rounded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(fontSize: 10.5, color: _kMuted),
                  ),
                  Text(
                    value,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: _kNavy,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.edit_rounded, size: 15, color: color),
          ],
        ),
      ),
    );
  }
}
