// lib/shared/widgets/fnb_time_picker_sheet.dart
// Bộ chọn giờ 24h hiện đại cho F&B (Mobile / Tablet / Web):
// thay thế đồng hồ kim 24h khó bấm bằng bánh xe cuộn Giờ:Phút + nút ±15p + mốc giờ phổ biến + cộng nhanh +4h/+5h/+8h + chế độ nhập số.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/utils/shift_schedule_utils.dart';

const _kNavy = Color(0xFF1C2151);
const _kOrange = Color(0xFFFF6B35);
const _kBorder = Color(0xFFE5E7F0);
const _kSurface = Color(0xFFF7F8FC);
const _kMuted = Color(0xFF6B7280);
const _kGreen = Color(0xFF0F9D69);
const _kAmber = Color(0xFFD97706);

/// Mở bộ chọn giờ hiện đại (bottom sheet trên Mobile < 600px, dialog gọn trên Tablet/PC >= 600px).
Future<TimeOfDay?> showFnbTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  required String title,
  String? subtitle,
  TimeOfDay? referenceStartTime,
  TimeOfDay? pairedEndTime,
  bool isEndPicker = false,
  Color accentColor = _kNavy,
}) {
  final isWide = MediaQuery.sizeOf(context).width >= 600;
  final body = FnbTimePickerSheet(
    initialTime: initialTime,
    title: title,
    subtitle: subtitle,
    referenceStartTime: referenceStartTime,
    pairedEndTime: pairedEndTime,
    isEndPicker: isEndPicker,
    accentColor: accentColor,
    isDialog: isWide,
  );

  if (isWide) {
    return showDialog<TimeOfDay>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 700),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: body,
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<TimeOfDay>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => body,
  );
}

class FnbTimePickerSheet extends StatefulWidget {
  final TimeOfDay initialTime;
  final String title;
  final String? subtitle;
  final TimeOfDay? referenceStartTime;
  final TimeOfDay? pairedEndTime;
  final bool isEndPicker;
  final Color accentColor;
  final bool isDialog;

  const FnbTimePickerSheet({
    super.key,
    required this.initialTime,
    required this.title,
    this.subtitle,
    this.referenceStartTime,
    this.pairedEndTime,
    this.isEndPicker = false,
    this.accentColor = _kNavy,
    this.isDialog = false,
  });

  @override
  State<FnbTimePickerSheet> createState() => _FnbTimePickerSheetState();
}

class _FnbTimePickerSheetState extends State<FnbTimePickerSheet> {
  static const _startQuickTimes = <(int, int)>[
    (6, 0),
    (7, 0),
    (8, 0),
    (9, 0),
    (12, 0),
    (14, 0),
    (16, 30),
    (17, 0),
    (18, 0),
    (22, 0),
  ];

  static const _endQuickTimes = <(int, int)>[
    (12, 0),
    (14, 0),
    (15, 0),
    (17, 0),
    (18, 0),
    (21, 0),
    (22, 0),
    (23, 0),
    (0, 0),
    (6, 0),
  ];

  static const _quickDurationHours = <int>[4, 5, 6, 8, 9, 10, 12];

  late int _hour;
  late int _minute;
  late bool _fineMinuteStep; // false = bước 5 phút, true = từng phút 00..59
  bool _manualMode = false;
  bool _syncingWheel = false;

  late FixedExtentScrollController _hourWheelCtrl;
  late FixedExtentScrollController _minuteWheelCtrl;
  late TextEditingController _hourTextCtrl;
  late TextEditingController _minuteTextCtrl;
  final FocusNode _hourFocus = FocusNode();
  final FocusNode _minuteFocus = FocusNode();
  String? _inputError;

  List<int> get _minuteValues => _fineMinuteStep
      ? List<int>.generate(60, (i) => i)
      : List<int>.generate(12, (i) => i * 5);

  @override
  void initState() {
    super.initState();
    _hour = widget.initialTime.hour.clamp(0, 23);
    _minute = widget.initialTime.minute.clamp(0, 59);
    _fineMinuteStep = _minute % 5 != 0;

    _hourWheelCtrl = FixedExtentScrollController(initialItem: _hour);
    _minuteWheelCtrl = FixedExtentScrollController(
      initialItem: _minuteIndexFor(_minute),
    );
    _hourTextCtrl = TextEditingController(
      text: _hour.toString().padLeft(2, '0'),
    );
    _minuteTextCtrl = TextEditingController(
      text: _minute.toString().padLeft(2, '0'),
    );
  }

  @override
  void dispose() {
    _hourWheelCtrl.dispose();
    _minuteWheelCtrl.dispose();
    _hourTextCtrl.dispose();
    _minuteTextCtrl.dispose();
    _hourFocus.dispose();
    _minuteFocus.dispose();
    super.dispose();
  }

  int _minuteIndexFor(int minute) {
    if (_fineMinuteStep) return minute.clamp(0, 59);
    return (minute ~/ 5).clamp(0, 11);
  }

  void _setTime(int hour, int minute, {bool animate = true}) {
    final nextH = hour.clamp(0, 23);
    final nextM = minute.clamp(0, 59);
    final needFine = nextM % 5 != 0;

    setState(() {
      _hour = nextH;
      _minute = nextM;
      _inputError = null;
      if (needFine && !_fineMinuteStep) {
        _fineMinuteStep = true;
        _minuteWheelCtrl.dispose();
        _minuteWheelCtrl = FixedExtentScrollController(
          initialItem: _minuteIndexFor(_minute),
        );
      }
      _hourTextCtrl.text = _hour.toString().padLeft(2, '0');
      _minuteTextCtrl.text = _minute.toString().padLeft(2, '0');
    });

    if (!_manualMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _syncWheels(animate: animate);
      });
    }
  }

  void _syncWheels({bool animate = true}) {
    _syncingWheel = true;
    try {
      if (_hourWheelCtrl.hasClients && _hourWheelCtrl.selectedItem != _hour) {
        if (animate) {
          _hourWheelCtrl.animateToItem(
            _hour,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        } else {
          _hourWheelCtrl.jumpToItem(_hour);
        }
      }
      final targetMinIdx = _minuteIndexFor(_minute);
      if (_minuteWheelCtrl.hasClients &&
          _minuteWheelCtrl.selectedItem != targetMinIdx) {
        if (animate) {
          _minuteWheelCtrl.animateToItem(
            targetMinIdx,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        } else {
          _minuteWheelCtrl.jumpToItem(targetMinIdx);
        }
      }
    } finally {
      Future<void>.delayed(const Duration(milliseconds: 240), () {
        if (mounted) _syncingWheel = false;
      });
    }
  }

  void _stepMinutes(int delta) {
    HapticFeedback.selectionClick();
    final next = addMinutesToTime(_hour, _minute, delta);
    _setTime(next.hour, next.minute);
  }

  void _toggleMinuteGranularity() {
    HapticFeedback.selectionClick();
    setState(() {
      _fineMinuteStep = !_fineMinuteStep;
      if (!_fineMinuteStep) {
        _minute = ((_minute + 2) ~/ 5 * 5) % 60;
        _minuteTextCtrl.text = _minute.toString().padLeft(2, '0');
      }
      _minuteWheelCtrl.dispose();
      _minuteWheelCtrl = FixedExtentScrollController(
        initialItem: _minuteIndexFor(_minute),
      );
    });
  }

  void _toggleManualMode() {
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _manualMode = !_manualMode;
      _inputError = null;
      _hourTextCtrl.text = _hour.toString().padLeft(2, '0');
      _minuteTextCtrl.text = _minute.toString().padLeft(2, '0');
    });
    if (!_manualMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncWheels(animate: false);
      });
    }
  }

  void _onManualChanged() {
    final h = int.tryParse(_hourTextCtrl.text.trim());
    final m = int.tryParse(_minuteTextCtrl.text.trim());
    if (h == null || h < 0 || h > 23) {
      setState(() => _inputError = 'Giờ phải từ 00 đến 23');
      return;
    }
    if (m == null || m < 0 || m > 59) {
      setState(() => _inputError = 'Phút phải từ 00 đến 59');
      return;
    }
    setState(() {
      _hour = h;
      _minute = m;
      _inputError = null;
    });
  }

  void _confirm() {
    if (_manualMode) {
      final h = int.tryParse(_hourTextCtrl.text.trim());
      final m = int.tryParse(_minuteTextCtrl.text.trim());
      if (h == null || h < 0 || h > 23) {
        setState(() => _inputError = 'Giờ phải từ 00 đến 23');
        return;
      }
      if (m == null || m < 0 || m > 59) {
        setState(() => _inputError = 'Phút phải từ 00 đến 59');
        return;
      }
      _hour = h;
      _minute = m;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.pop(context, TimeOfDay(hour: _hour, minute: _minute));
  }

  Widget? _buildDurationPreview() {
    int? startH;
    int? startM;
    int? endH;
    int? endM;
    if (widget.isEndPicker && widget.referenceStartTime != null) {
      startH = widget.referenceStartTime!.hour;
      startM = widget.referenceStartTime!.minute;
      endH = _hour;
      endM = _minute;
    } else if (!widget.isEndPicker && widget.pairedEndTime != null) {
      startH = _hour;
      startM = _minute;
      endH = widget.pairedEndTime!.hour;
      endM = widget.pairedEndTime!.minute;
    }
    if (startH == null || startM == null || endH == null || endM == null) {
      return null;
    }
    final mins = shiftDurationMinutes(startH, startM, endH, endM);
    final overnight = isOvernightShift(startH, startM, endH, endM);

    if (mins == 0) {
      return Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0xFFFECACA)),
        ),
        child: const Text(
          'Trùng với mốc còn lại — hãy chọn giờ khác',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFFB91C1C),
          ),
        ),
      );
    }

    final bg = overnight ? const Color(0xFFFFFBEB) : const Color(0xFFECFDF5);
    final border =
        overnight ? const Color(0xFFFDE68A) : const Color(0xFFA7F3D0);
    final fg = overnight ? _kAmber : _kGreen;
    final rangeStr =
        '${formatTime24(startH, startM)} → ${formatTime24(endH, endM)}';
    final durStr = formatShiftDuration(mins);

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            overnight ? Icons.nights_stay_rounded : Icons.schedule_rounded,
            size: 13.5,
            color: fg,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              overnight
                  ? '$rangeStr · $durStr (qua đêm +1 ngày)'
                  : '$rangeStr · $durStr',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final quickTimes = widget.isEndPicker ? _endQuickTimes : _startQuickTimes;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final durationBadge = _buildDurationPreview();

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
              // ── Header ──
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
                                widget.title,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  color: _kNavy,
                                ),
                              ),
                              if (widget.subtitle != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    widget.subtitle!,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: _kMuted,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        // Chuyển đổi nhanh Cuộn chọn <-> Nhập số
                        OutlinedButton.icon(
                          onPressed: _toggleManualMode,
                          icon: Icon(
                            _manualMode
                                ? Icons.view_day_rounded
                                : Icons.keyboard_rounded,
                            size: 15,
                          ),
                          label: Text(
                            _manualMode ? 'Cuộn chọn' : 'Nhập số',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _kNavy,
                            side: const BorderSide(color: _kBorder),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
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

              // ── Body scrollable ──
              Flexible(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Digital time banner + nút ±15 phút
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: _kSurface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: _kBorder),
                        ),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _StepChipButton(
                                  key: const ValueKey('time_picker_minus_15'),
                                  label: '−15p',
                                  onTap: () => _stepMinutes(-15),
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      formatTime24(_hour, _minute),
                                      key: const ValueKey(
                                        'time_picker_readout',
                                      ),
                                      style: TextStyle(
                                        fontSize: 32,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.2,
                                        color: widget.accentColor,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                _StepChipButton(
                                  key: const ValueKey('time_picker_plus_15'),
                                  label: '+15p',
                                  onTap: () => _stepMinutes(15),
                                ),
                              ],
                            ),
                            if (durationBadge != null) durationBadge,
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Đặt nhanh theo số giờ làm (khi đang chọn giờ kết thúc)
                      if (widget.isEndPicker &&
                          widget.referenceStartTime != null) ...[
                        const Text(
                          'Đặt nhanh theo số giờ làm',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _kMuted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: _quickDurationHours.map((hrs) {
                              final target = addMinutesToTime(
                                widget.referenceStartTime!.hour,
                                widget.referenceStartTime!.minute,
                                hrs * 60,
                              );
                              final selected =
                                  _hour == target.hour &&
                                  _minute == target.minute;
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(
                                    '+${hrs}h (${formatTime24(target.hour, target.minute)})',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: selected ? Colors.white : _kNavy,
                                    ),
                                  ),
                                  selected: selected,
                                  selectedColor: _kOrange,
                                  backgroundColor: const Color(0xFFFFF8F0),
                                  side: BorderSide(
                                    color: selected
                                        ? _kOrange
                                        : const Color(0xFFFED7AA),
                                  ),
                                  showCheckmark: false,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) {
                                    HapticFeedback.selectionClick();
                                    _setTime(target.hour, target.minute);
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Chọn giờ: Bánh xe cuộn HOẶC Nhập số trực tiếp
                      if (_manualMode) ...[
                        _buildManualInputBox(),
                      ] else ...[
                        _buildWheelPickers(),
                      ],
                      const SizedBox(height: 14),

                      // Mốc giờ phổ biến 1 chạm
                      const Text(
                        'Mốc giờ phổ biến (1 chạm)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _kMuted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: quickTimes.map((t) {
                          final selected = _hour == t.$1 && _minute == t.$2;
                          final label = formatTime24(t.$1, t.$2);
                          return InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              _setTime(t.$1, t.$2);
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: selected ? _kNavy : Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: selected ? _kNavy : _kBorder,
                                ),
                              ),
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: selected ? Colors.white : _kNavy,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Sticky Footer ──
              Container(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: _kBorder)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: SizedBox(
                        height: 46,
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _kNavy,
                            side: const BorderSide(color: _kBorder),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Huỷ',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 4,
                      child: SizedBox(
                        height: 46,
                        child: FilledButton(
                          key: const ValueKey('time_picker_confirm_btn'),
                          onPressed: _inputError != null ? null : _confirm,
                          style: FilledButton.styleFrom(
                            backgroundColor: _kNavy,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: Text(
                            'Chọn ${formatTime24(_hour, _minute)}',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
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
    );
  }

  Widget _buildWheelPickers() {
    final minuteItems = _minuteValues;
    return Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Cuộn chọn Giờ & Phút (24h)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _kMuted,
                ),
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _toggleMinuteGranularity,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(
                  _fineMinuteStep ? 'Bước 5 phút' : 'Chọn từng phút',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: _kOrange,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            color: _kSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _kBorder),
          ),
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(0, 8, 0, 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'GIỜ',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: _kMuted,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'PHÚT',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: _kMuted,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 136,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Dải nền highlight hàng đang chọn (căn chính giữa tuyệt đối)
                    IgnorePointer(
                      child: Container(
                        height: 44,
                        margin: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: widget.accentColor.withValues(alpha: 0.35),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: _kNavy.withValues(alpha: 0.05),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: ListWheelScrollView.useDelegate(
                            key: const ValueKey('time_picker_hour_wheel'),
                            controller: _hourWheelCtrl,
                            itemExtent: 42,
                            diameterRatio: 1.6,
                            physics: const FixedExtentScrollPhysics(),
                            onSelectedItemChanged: (idx) {
                              if (_syncingWheel) return;
                              HapticFeedback.selectionClick();
                              setState(() {
                                _hour = idx;
                                _hourTextCtrl.text =
                                    idx.toString().padLeft(2, '0');
                              });
                            },
                            childDelegate: ListWheelChildBuilderDelegate(
                              childCount: 24,
                              builder: (ctx, i) {
                                final active = i == _hour;
                                return GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _setTime(i, _minute),
                                  child: Center(
                                    child: Text(
                                      i.toString().padLeft(2, '0'),
                                      style: TextStyle(
                                        fontSize: active ? 22 : 16,
                                        fontWeight: active
                                            ? FontWeight.w900
                                            : FontWeight.w500,
                                        color: active
                                            ? widget.accentColor
                                            : _kMuted.withValues(alpha: 0.65),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        const Text(
                          ':',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: _kNavy,
                          ),
                        ),
                        Expanded(
                          child: ListWheelScrollView.useDelegate(
                            key: ValueKey(
                              'time_picker_minute_wheel_${_fineMinuteStep ? 1 : 5}',
                            ),
                            controller: _minuteWheelCtrl,
                            itemExtent: 42,
                            diameterRatio: 1.6,
                            physics: const FixedExtentScrollPhysics(),
                            onSelectedItemChanged: (idx) {
                              if (_syncingWheel) return;
                              HapticFeedback.selectionClick();
                              final m = minuteItems[idx];
                              setState(() {
                                _minute = m;
                                _minuteTextCtrl.text =
                                    m.toString().padLeft(2, '0');
                              });
                            },
                            childDelegate: ListWheelChildBuilderDelegate(
                              childCount: minuteItems.length,
                              builder: (ctx, idx) {
                                final m = minuteItems[idx];
                                final active = m == _minute;
                                return GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _setTime(_hour, m),
                                  child: Center(
                                    child: Text(
                                      m.toString().padLeft(2, '0'),
                                      style: TextStyle(
                                        fontSize: active ? 22 : 16,
                                        fontWeight: active
                                            ? FontWeight.w900
                                            : FontWeight.w500,
                                        color: active
                                            ? widget.accentColor
                                            : _kMuted.withValues(alpha: 0.65),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildManualInputBox() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        children: [
          const Text(
            'Nhập trực tiếp theo định dạng 24 giờ (VD: 07 : 30 hoặc 22 : 00)',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: _kMuted),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 96,
                child: TextField(
                  key: const ValueKey('time_picker_hour_input'),
                  controller: _hourTextCtrl,
                  focusNode: _hourFocus,
                  keyboardType: TextInputType.number,
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  textAlign: TextAlign.center,
                  textInputAction: TextInputAction.next,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(2),
                  ],
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    color: _kNavy,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Giờ (0–23)',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onChanged: (v) {
                    _onManualChanged();
                    if (v.length == 2) _minuteFocus.requestFocus();
                  },
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  ':',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: _kNavy,
                  ),
                ),
              ),
              SizedBox(
                width: 96,
                child: TextField(
                  key: const ValueKey('time_picker_minute_input'),
                  controller: _minuteTextCtrl,
                  focusNode: _minuteFocus,
                  keyboardType: TextInputType.number,
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  textAlign: TextAlign.center,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(2),
                  ],
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    color: _kNavy,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Phút (0–59)',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onChanged: (_) => _onManualChanged(),
                  onSubmitted: (_) => _confirm(),
                ),
              ),
            ],
          ),
          if (_inputError != null) ...[
            const SizedBox(height: 8),
            Text(
              _inputError!,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFFB91C1C),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StepChipButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _StepChipButton({super.key, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _kBorder),
          ),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: _kNavy,
            ),
          ),
        ),
      ),
    );
  }
}
