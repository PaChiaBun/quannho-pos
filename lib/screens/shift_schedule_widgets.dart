// lib/screens/shift_schedule_widgets.dart
// Bộ widget giao diện hiện đại cho Khung giờ & Ca làm việc F&B:
// thanh timeline 24h trực quan, hộp hướng dẫn !, mẫu chia ca F&B 1 chạm, chọn nhiều nhân viên vào ca.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/staff_service.dart'
    show ShiftConfig, StaffMember, StaffService;
import '../core/utils/shift_schedule_utils.dart';

const _kNavy = Color(0xFF1C2151);
const _kOrange = Color(0xFFFF6B35);
const _kCream = Color(0xFFFFF8F0);
const _kBorder = Color(0xFFE5E7F0);
const _kSurface = Color(0xFFF7F8FC);
const _kMuted = Color(0xFF6B7280);
const _kGreen = Color(0xFF0F9D69);
const _kAmber = Color(0xFFD97706);

/// Icon trực quan theo khung giờ ca (sáng / chiều / tối / khuya).
IconData iconForShiftTime(
  int startHour,
  int startMinute,
  int endHour,
  int endMinute,
) {
  if (isOvernightShift(startHour, startMinute, endHour, endMinute) ||
      startHour >= 21 ||
      startHour < 5) {
    return Icons.nights_stay_rounded;
  }
  if (startHour < 12) return Icons.wb_sunny_rounded;
  if (startHour < 17) return Icons.wb_twilight_rounded;
  return Icons.nightlight_round;
}

Color parseShiftHexColor(String hex) {
  try {
    return Color(int.parse('FF${hex.replaceAll('#', '')}', radix: 16));
  } catch (_) {
    return const Color(0xFF0EA5E9);
  }
}

/// Nút chấm than (!) tròn đồng bộ với màn Cấu hình lương — bấm mở hộp giải thích F&B.
class ShiftInfoHintButton extends StatelessWidget {
  final String title;
  final String whatIsIt;
  final String tip;
  final bool darkBackground;

  const ShiftInfoHintButton({
    super.key,
    required this.title,
    required this.whatIsIt,
    required this.tip,
    this.darkBackground = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Giải thích: $title',
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => showShiftInfoHint(
          context,
          title: title,
          whatIsIt: whatIsIt,
          tip: tip,
        ),
        child: Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: darkBackground
                ? Colors.white.withValues(alpha: 0.16)
                : const Color(0xFFFFF1E6),
            shape: BoxShape.circle,
            border: Border.all(
              color: darkBackground
                  ? Colors.white.withValues(alpha: 0.45)
                  : const Color(0xFFFDBA74),
            ),
          ),
          child: Text(
            '!',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: darkBackground ? Colors.white : _kOrange,
              height: 1,
            ),
          ),
        ),
      ),
    );
  }
}

/// Hộp giải thích "Cái này là gì?" & "Gợi ý nên chỉnh" (BottomSheet trên Mobile, Dialog trên Tablet/PC).
Future<void> showShiftInfoHint(
  BuildContext context, {
  required String title,
  required String whatIsIt,
  required String tip,
}) {
  final isWide = MediaQuery.sizeOf(context).width >= 600;
  final content = Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: Color(0xFFFFF1E6),
                shape: BoxShape.circle,
              ),
              child: const Text(
                '!',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: _kOrange,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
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
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: _kNavy,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          whatIsIt,
          style: const TextStyle(
            fontSize: 13.5,
            color: Color(0xFF374151),
            height: 1.45,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _kCream,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFED7AA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(
                    Icons.lightbulb_outline_rounded,
                    size: 15,
                    color: Color(0xFFC2410C),
                  ),
                  SizedBox(width: 6),
                  Text(
                    'Gợi ý nên chỉnh',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF9A3412),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                tip,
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
            onPressed: () => Navigator.pop(context),
            style: FilledButton.styleFrom(
              backgroundColor: _kNavy,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Đã hiểu',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
    ),
  );

  if (isWide) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: content,
        ),
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => SafeArea(top: false, child: content),
  );
}

/// Thanh timeline 24 giờ cho toàn bộ các ca đang chạy của quán + mốc giờ hiện tại.
class ShiftTimelineOverviewBar extends StatelessWidget {
  final List<ShiftConfig> shifts;
  final DateTime now;
  final int unassignedStaffCount;

  const ShiftTimelineOverviewBar({
    super.key,
    required this.shifts,
    required this.now,
    required this.unassignedStaffCount,
  });

  @override
  Widget build(BuildContext context) {
    final segments = buildTimelineSegments(shifts);
    final coveredMins = totalCoveredMinutesInDay(shifts);
    final overlaps = detectShiftOverlaps(shifts);
    final nowFraction = (now.hour * 60 + now.minute) / 1440.0;
    final activeShifts = shifts.where((s) => s.isCurrentShift(now)).toList();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.view_timeline_rounded, size: 15, color: _kNavy),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Độ phủ ca trong ngày (24h)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: _kNavy,
                  ),
                ),
              ),
              Text(
                coveredMins >= 1440
                    ? 'Phủ trọn 24/24h'
                    : 'Phủ ${formatShiftDuration(coveredMins)}/ngày',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: _kMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Thanh 24 giờ
          LayoutBuilder(
            builder: (context, constraints) {
              final barW = constraints.maxWidth;
              return SizedBox(
                height: 24,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.centerLeft,
                  children: [
                    // Nền trống 24h
                    Container(
                      height: 14,
                      width: barW,
                      decoration: BoxDecoration(
                        color: const Color(0xFFE5E7EB),
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                    // Các đoạn ca
                    ...segments.map((seg) {
                      final left = seg.startFraction * barW;
                      final width = (seg.widthFraction * barW).clamp(4.0, barW);
                      return Positioned(
                        left: left,
                        width: width,
                        top: 5,
                        height: 14,
                        child: Container(
                          decoration: BoxDecoration(
                            color: seg.shift.colorValue.withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.7),
                              width: 0.8,
                            ),
                          ),
                        ),
                      );
                    }),
                    // Kim chỉ thời điểm hiện tại
                    Positioned(
                      left: (nowFraction * barW - 1.5).clamp(0.0, barW - 3),
                      top: 1,
                      bottom: 1,
                      child: Container(
                        width: 3,
                        decoration: BoxDecoration(
                          color: _kOrange,
                          borderRadius: BorderRadius.circular(2),
                          boxShadow: [
                            BoxShadow(
                              color: _kOrange.withValues(alpha: 0.45),
                              blurRadius: 4,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('00h', style: TextStyle(fontSize: 10, color: _kMuted)),
              Text('06h', style: TextStyle(fontSize: 10, color: _kMuted)),
              Text('12h', style: TextStyle(fontSize: 10, color: _kMuted)),
              Text('18h', style: TextStyle(fontSize: 10, color: _kMuted)),
              Text('24h', style: TextStyle(fontSize: 10, color: _kMuted)),
            ],
          ),
          const SizedBox(height: 10),

          // Các thẻ trạng thái tức thì
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _StatusTag(
                icon: activeShifts.isNotEmpty
                    ? Icons.radio_button_checked_rounded
                    : Icons.pause_circle_outline_rounded,
                label: activeShifts.isNotEmpty
                    ? 'Đang chạy (${formatTime24(now.hour, now.minute)}): ${activeShifts.map((e) => e.name).join(', ')}'
                    : 'Ngoài khung giờ ca (${formatTime24(now.hour, now.minute)})',
                color: activeShifts.isNotEmpty ? _kGreen : _kMuted,
                bgColor: activeShifts.isNotEmpty
                    ? const Color(0xFFECFDF5)
                    : Colors.white,
              ),
              if (unassignedStaffCount > 0)
                _StatusTag(
                  icon: Icons.person_outline_rounded,
                  label: '$unassignedStaffCount NV chưa xếp ca',
                  color: _kAmber,
                  bgColor: const Color(0xFFFFFBEB),
                ),
              if (overlaps.isNotEmpty)
                _StatusTag(
                  icon: Icons.compare_arrows_rounded,
                  label:
                      'Giao ca: ${overlaps.first.first.name} & ${overlaps.first.second.name} (${formatShiftDurationCompact(overlaps.first.overlapMinutes)})',
                  color: const Color(0xFF2563EB),
                  bgColor: const Color(0xFFEFF6FF),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusTag extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final Color bgColor;

  const _StatusTag({
    required this.icon,
    required this.label,
    required this.color,
    required this.bgColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: color),
          const SizedBox(width: 4),
          Flexible(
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
    );
  }
}

/// Thanh preview 24h mini dùng ngay trong form Thêm/Sửa ca.
class ShiftDraftTimelinePreview extends StatelessWidget {
  final int startHour;
  final int startMinute;
  final int endHour;
  final int endMinute;
  final Color accentColor;
  final List<ShiftOverlapInfo> overlaps;

  const ShiftDraftTimelinePreview({
    super.key,
    required this.startHour,
    required this.startMinute,
    required this.endHour,
    required this.endMinute,
    required this.accentColor,
    this.overlaps = const [],
  });

  @override
  Widget build(BuildContext context) {
    final mins = shiftDurationMinutes(startHour, startMinute, endHour, endMinute);
    final overnight =
        isOvernightShift(startHour, startMinute, endHour, endMinute);
    final draftShift = ShiftConfig(
      id: '__preview__',
      storeId: '',
      name: '',
      startHour: startHour,
      startMinute: startMinute,
      endHour: endHour,
      endMinute: endMinute,
    );
    final segs = buildTimelineSegments([draftShift]);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: mins == 0
            ? const Color(0xFFFEF2F2)
            : (overnight ? const Color(0xFFFFFBEB) : _kSurface),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: mins == 0
              ? const Color(0xFFFECACA)
              : (overnight ? const Color(0xFFFDE68A) : _kBorder),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                mins == 0
                    ? Icons.error_outline_rounded
                    : (overnight
                          ? Icons.nights_stay_rounded
                          : Icons.timelapse_rounded),
                size: 16,
                color: mins == 0
                    ? const Color(0xFFB91C1C)
                    : (overnight ? _kAmber : _kGreen),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  mins == 0
                      ? 'Giờ bắt đầu và kết thúc đang trùng nhau'
                      : overnight
                            ? 'Thời lượng: ${formatShiftDuration(mins)} · Qua đêm (+1 ngày)'
                            : 'Thời lượng ca: ${formatShiftDuration(mins)}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: mins == 0
                        ? const Color(0xFFB91C1C)
                        : (overnight ? const Color(0xFF92400E) : _kNavy),
                  ),
                ),
              ),
            ],
          ),
          if (mins > 0) ...[
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                return SizedBox(
                  height: 10,
                  child: Stack(
                    children: [
                      Container(
                        width: w,
                        height: 10,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE5E7EB),
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                      ...segs.map(
                        (seg) => Positioned(
                          left: seg.startFraction * w,
                          width: (seg.widthFraction * w).clamp(4.0, w),
                          top: 0,
                          bottom: 0,
                          child: Container(
                            decoration: BoxDecoration(
                              color: accentColor,
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 3),
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('00h', style: TextStyle(fontSize: 9.5, color: _kMuted)),
                Text('06h', style: TextStyle(fontSize: 9.5, color: _kMuted)),
                Text('12h', style: TextStyle(fontSize: 9.5, color: _kMuted)),
                Text('18h', style: TextStyle(fontSize: 9.5, color: _kMuted)),
                Text('24h', style: TextStyle(fontSize: 9.5, color: _kMuted)),
              ],
            ),
          ],
          if (overlaps.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  size: 14,
                  color: Color(0xFF2563EB),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'Giao khung giờ với ${overlaps.map((o) => '${o.second.name} (${o.second.timeLabel})').join(', ')} — vẫn lưu được nếu quán có giờ giao ca.',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF1E40AF),
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Sheet chọn nhanh Mẫu chia ca F&B thực tế (2 ca / 3 ca / Ca gãy / 24-7).
Future<FnbShiftTemplatePack?> showFnbShiftTemplatePicker({
  required BuildContext context,
  required int existingShiftCount,
}) {
  final isWide = MediaQuery.sizeOf(context).width >= 600;
  final body = _FnbShiftTemplatePickerBody(
    existingShiftCount: existingShiftCount,
    isDialog: isWide,
  );
  if (isWide) {
    return showDialog<FnbShiftTemplatePack>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 680),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: body,
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<FnbShiftTemplatePack>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => body,
  );
}

class _FnbShiftTemplatePickerBody extends StatelessWidget {
  final int existingShiftCount;
  final bool isDialog;

  const _FnbShiftTemplatePickerBody({
    required this.existingShiftCount,
    required this.isDialog,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: isDialog
            ? BorderRadius.circular(24)
            : const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
              child: Column(
                children: [
                  if (!isDialog)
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
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Mẫu chia ca F&B thực tế',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: _kNavy,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Chọn 1 mô hình gần nhất với quán, sau đó chỉnh giờ tuỳ ý',
                              style: TextStyle(fontSize: 12, color: _kMuted),
                            ),
                          ],
                        ),
                      ),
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
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                itemCount: kFnbShiftTemplatePacks.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, idx) {
                  final pack = kFnbShiftTemplatePacks[idx];
                  return InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.pop(context, pack),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: idx == 0 ? _kCream : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: idx == 0
                              ? const Color(0xFFFDBA74)
                              : _kBorder,
                          width: idx == 0 ? 1.4 : 1,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  pack.title,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: _kNavy,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: idx == 0
                                      ? _kOrange.withValues(alpha: 0.14)
                                      : _kSurface,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  pack.badge,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: idx == 0 ? _kOrange : _kNavy,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            pack.subtitle,
                            style: const TextStyle(
                              fontSize: 12,
                              color: _kMuted,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: pack.shifts.map((s) {
                              final c = parseShiftHexColor(s.color);
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: c.withValues(alpha: 0.35),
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
                                    Flexible(
                                      child: Text(
                                        '${s.name} · ${s.timeRangeLabel}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: _kNavy,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (existingShiftCount > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: Text(
                  'Áp mẫu sẽ thay thế $existingShiftCount ca hiện tại bằng bộ ca mới (sẽ hỏi xác nhận trước khi thực hiện).',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11.5, color: _kMuted),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Sheet chọn nhiều nhân viên vào một ca — phân nhóm rõ: Trong ca này / Chưa xếp ca / Đang ở ca khác.
Future<Set<String>?> showMultiStaffShiftAssignSheet({
  required BuildContext context,
  required ShiftConfig shift,
  required List<StaffMember> allStaff,
  required Map<String, ShiftConfig> shiftsById,
}) {
  final isWide = MediaQuery.sizeOf(context).width >= 600;
  final body = _MultiStaffShiftAssignBody(
    shift: shift,
    allStaff: allStaff,
    shiftsById: shiftsById,
    isDialog: isWide,
  );
  if (isWide) {
    return showDialog<Set<String>>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 640),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: body,
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => body,
  );
}

class _MultiStaffShiftAssignBody extends StatefulWidget {
  final ShiftConfig shift;
  final List<StaffMember> allStaff;
  final Map<String, ShiftConfig> shiftsById;
  final bool isDialog;

  const _MultiStaffShiftAssignBody({
    required this.shift,
    required this.allStaff,
    required this.shiftsById,
    required this.isDialog,
  });

  @override
  State<_MultiStaffShiftAssignBody> createState() =>
      _MultiStaffShiftAssignBodyState();
}

class _MultiStaffShiftAssignBodyState
    extends State<_MultiStaffShiftAssignBody> {
  late Set<String> _selectedIds;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selectedIds = widget.allStaff
        .where((m) => !m.isOwner && m.shiftConfigId == widget.shift.id)
        .map((m) => m.userId)
        .toSet();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.shift.colorValue;
    final candidates = widget.allStaff.where((m) => !m.isOwner).where((m) {
      if (_query.trim().isEmpty) return true;
      final q = _query.trim().toLowerCase();
      return m.name.toLowerCase().contains(q) ||
          m.role.toLowerCase().contains(q);
    }).toList();

    final inThisShift = candidates
        .where((m) => _selectedIds.contains(m.userId))
        .toList();
    final unassigned = candidates
        .where(
          (m) =>
              !_selectedIds.contains(m.userId) &&
              (m.shiftConfigId == null ||
                  !widget.shiftsById.containsKey(m.shiftConfigId) ||
                  m.shiftConfigId == widget.shift.id),
        )
        .toList();
    final inOtherShift = candidates
        .where(
          (m) =>
              !_selectedIds.contains(m.userId) &&
              m.shiftConfigId != null &&
              m.shiftConfigId != widget.shift.id &&
              widget.shiftsById.containsKey(m.shiftConfigId),
        )
        .toList();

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
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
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
                                'Xếp nhân viên · ${widget.shift.name}',
                                style: const TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w900,
                                  color: _kNavy,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${widget.shift.timeLabel} · Đang chọn ${_selectedIds.length} nhân viên',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: _kMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Đóng',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded, color: _kMuted),
                        ),
                      ],
                    ),
                    if (widget.allStaff.where((m) => !m.isOwner).length > 5) ...[
                      const SizedBox(height: 10),
                      TextField(
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                          hintText: 'Tìm theo tên hoặc vai trò...',
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                          isDense: true,
                          filled: true,
                          fillColor: _kSurface,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: _kBorder),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: _kBorder),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1, color: _kBorder),
              Flexible(
                child: candidates.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(28),
                        child: Text(
                          'Chưa có nhân viên nào (Chủ quán không cần xếp ca).',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: _kMuted),
                        ),
                      )
                    : ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        children: [
                          if (inThisShift.isNotEmpty) ...[
                            _GroupHeader(
                              label: 'Trong ${widget.shift.name} (${inThisShift.length})',
                              color: accent,
                            ),
                            ...inThisShift.map(
                              (m) => _buildStaffTile(m, accent, null),
                            ),
                            const SizedBox(height: 10),
                          ],
                          if (unassigned.isNotEmpty) ...[
                            _GroupHeader(
                              label: 'Chưa xếp ca (${unassigned.length})',
                              color: _kNavy,
                            ),
                            ...unassigned.map(
                              (m) => _buildStaffTile(m, accent, null),
                            ),
                            const SizedBox(height: 10),
                          ],
                          if (inOtherShift.isNotEmpty) ...[
                            _GroupHeader(
                              label: 'Đang ở ca khác (${inOtherShift.length})',
                              color: _kAmber,
                            ),
                            ...inOtherShift.map(
                              (m) => _buildStaffTile(
                                m,
                                accent,
                                widget.shiftsById[m.shiftConfigId]?.name,
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: _kBorder)),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(context, _selectedIds),
                    style: FilledButton.styleFrom(
                      backgroundColor: _kNavy,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: Text(
                      'Lưu phân ca (${_selectedIds.length} nhân viên)',
                      style: const TextStyle(
                        fontSize: 14,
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

  Widget _buildStaffTile(
    StaffMember m,
    Color accent,
    String? otherShiftName,
  ) {
    final checked = _selectedIds.contains(m.userId);
    final roleLabel = StaffService.isUnassignedRole(m.role)
        ? 'Chưa phân vai trò'
        : m.role;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          if (checked) {
            _selectedIds.remove(m.userId);
          } else {
            _selectedIds.add(m.userId);
          }
        });
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: checked ? accent.withValues(alpha: 0.08) : _kSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: checked ? accent.withValues(alpha: 0.45) : _kBorder,
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 17,
              backgroundColor: accent.withValues(alpha: 0.15),
              child: Text(
                m.name.isNotEmpty ? m.name[0].toUpperCase() : '?',
                style: TextStyle(
                  color: accent,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m.name,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: _kNavy,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        roleLabel,
                        style: const TextStyle(fontSize: 11.5, color: _kMuted),
                      ),
                      if (otherShiftName != null)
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
                          child: Text(
                            'Đang ở: $otherShiftName → chuyển sang ca này',
                            style: const TextStyle(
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
            const SizedBox(width: 8),
            Icon(
              checked
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: checked ? accent : Colors.grey.shade400,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  final String label;
  final Color color;

  const _GroupHeader({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}
