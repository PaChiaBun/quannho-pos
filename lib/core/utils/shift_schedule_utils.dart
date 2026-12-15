// lib/core/utils/shift_schedule_utils.dart
// Tiện ích thuần (pure logic) cho khung giờ & ca làm việc F&B thực tế:
// tính thời lượng ca, nhận diện ca qua đêm, dựng thanh thời gian 24h, phát hiện trùng giờ & mẫu chia ca F&B.
import '../services/staff_service.dart' show ShiftConfig;

/// Ngưỡng trần tối đa của 1 ca làm việc trước khi tự động cắt (14 tiếng).
const int kDefaultMaxShiftHours = 14;

/// Số giờ tạm cắt khi nhân viên chưa có khung ca phân công (8 tiếng).
const int kDefaultAutoCloseHours = 8;

/// Đệm sau giờ kết thúc ca được phân trước khi tự động cắt (2 tiếng).
const int kAssignedShiftBufferHours = 2;

/// Kết quả tính mốc tự động cắt ca (đồng bộ 1:1 với hàm SQL `compute_shift_auto_cutoff_v1`).
class ShiftAutoCutoffResult {
  final DateTime triggerAt;
  final DateTime autoClockOut;
  final String? matchedShiftName;

  const ShiftAutoCutoffResult({
    required this.triggerAt,
    required this.autoClockOut,
    this.matchedShiftName,
  });

  /// Trả `true` khi thời điểm `now` đã chạm/vượt ngưỡng tự cắt ca.
  bool isStaleAt(DateTime now) => !now.isBefore(triggerAt);
}

/// Tính mốc tự cắt ca theo khung ca phân công (nếu khớp) hoặc trần 14h / tạm cắt +8h.
/// Khớp ca khi giờ vào ca sớm tối đa 3h trước giờ bắt đầu ca, trước lúc kết ca ít nhất 15p,
/// và tổng khoảng tới lúc kết ca <= `maxHours`.
ShiftAutoCutoffResult computeShiftAutoCutoff({
  required DateTime clockInLocal,
  required DateTime nowLocal,
  ShiftConfig? assignedShift,
  int maxHours = kDefaultMaxShiftHours,
}) {
  final effectiveMax = maxHours < 4 ? 4 : maxHours;
  final ci = clockInLocal.toLocal();
  final now = nowLocal.toLocal();

  if (assignedShift != null && assignedShift.isActive) {
    final startMins = assignedShift.startHour * 60 + assignedShift.startMinute;
    final endMins = assignedShift.endHour * 60 + assignedShift.endMinute;
    if (startMins != endMins) {
      final baseDay = DateTime(ci.year, ci.month, ci.day);
      DateTime? bestEnd;
      int? bestDistSec;

      for (final dayOffset in const [-1, 0, 1]) {
        final day = baseDay.add(Duration(days: dayOffset));
        final schedStart = day.add(Duration(minutes: startMins));
        final schedEnd = endMins > startMins
            ? day.add(Duration(minutes: endMins))
            : day.add(Duration(days: 1, minutes: endMins));

        final earliestAllowed = schedStart.subtract(const Duration(hours: 3));
        final latestAllowed = schedEnd.subtract(const Duration(minutes: 15));
        final spanToEnd = schedEnd.difference(ci);

        if (!ci.isBefore(earliestAllowed) &&
            !ci.isAfter(latestAllowed) &&
            spanToEnd <= Duration(hours: effectiveMax)) {
          final dist = ci.difference(schedStart).inSeconds.abs();
          if (bestEnd == null || dist < bestDistSec!) {
            bestEnd = schedEnd;
            bestDistSec = dist;
          }
        }
      }

      if (bestEnd != null) {
        final triggerByShift = bestEnd.add(
          const Duration(hours: kAssignedShiftBufferHours),
        );
        final triggerByCap = ci.add(Duration(hours: effectiveMax));
        final triggerAt = triggerByShift.isBefore(triggerByCap)
            ? triggerByShift
            : triggerByCap;
        var cappedOut = bestEnd.isBefore(now) ? bestEnd : now;
        if (!cappedOut.isAfter(ci)) {
          final plus1 = ci.add(const Duration(minutes: 1));
          cappedOut = plus1.isBefore(now) ? plus1 : now;
        }
        return ShiftAutoCutoffResult(
          triggerAt: triggerAt,
          autoClockOut: cappedOut,
          matchedShiftName: assignedShift.name,
        );
      }
    }
  }

  final triggerAt = ci.add(Duration(hours: effectiveMax));
  final defaultOut = ci.add(const Duration(hours: kDefaultAutoCloseHours));
  var cappedOut = defaultOut.isBefore(now) ? defaultOut : now;
  if (!cappedOut.isAfter(ci)) {
    final plus1 = ci.add(const Duration(minutes: 1));
    cappedOut = plus1.isBefore(now) ? plus1 : now;
  }
  return ShiftAutoCutoffResult(
    triggerAt: triggerAt,
    autoClockOut: cappedOut,
    matchedShiftName: null,
  );
}

/// Kiểm tra một ca đang mở có đã vượt ngưỡng tối đa (treo quá hạn) hay chưa.
bool isOpenShiftStale(
  DateTime clockIn, {
  DateTime? now,
  ShiftConfig? assignedShift,
  int maxHours = kDefaultMaxShiftHours,
}) {
  final current = now ?? DateTime.now();
  return computeShiftAutoCutoff(
    clockInLocal: clockIn.toLocal(),
    nowLocal: current.toLocal(),
    assignedShift: assignedShift,
    maxHours: maxHours,
  ).isStaleAt(current.toLocal());
}

/// Một ca mẫu đơn lẻ (dùng làm chip chọn nhanh khi thêm/sửa ca).
class ShiftPresetOption {
  final String name;
  final int startHour;
  final int startMinute;
  final int endHour;
  final int endMinute;
  final String color;
  final String description;

  const ShiftPresetOption({
    required this.name,
    required this.startHour,
    this.startMinute = 0,
    required this.endHour,
    this.endMinute = 0,
    required this.color,
    required this.description,
  });

  String get timeRangeLabel =>
      '${formatTime24(startHour, startMinute)} – ${formatTime24(endHour, endMinute)}';

  int get durationMinutes =>
      shiftDurationMinutes(startHour, startMinute, endHour, endMinute);

  bool get isOvernight =>
      isOvernightShift(startHour, startMinute, endHour, endMinute);
}

/// Một bộ mẫu chia ca trọn ngày theo mô hình quán F&B thực tế.
class FnbShiftTemplatePack {
  final String id;
  final String title;
  final String subtitle;
  final String badge;
  final List<ShiftPresetOption> shifts;

  const FnbShiftTemplatePack({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.shifts,
  });
}

/// Đoạn hiển thị trên thanh timeline 24 giờ (0..1440 phút).
class ShiftTimelineSegment {
  final ShiftConfig shift;
  final int startMinuteOfDay;
  final int endMinuteOfDay;

  const ShiftTimelineSegment({
    required this.shift,
    required this.startMinuteOfDay,
    required this.endMinuteOfDay,
  });

  double get startFraction => startMinuteOfDay / 1440.0;
  double get widthFraction => (endMinuteOfDay - startMinuteOfDay) / 1440.0;
}

/// Cặp ca có khung giờ giao nhau (thông tin tham khảo cho giờ giao ca / cao điểm).
class ShiftOverlapInfo {
  final ShiftConfig first;
  final ShiftConfig second;
  final int overlapMinutes;

  const ShiftOverlapInfo({
    required this.first,
    required this.second,
    required this.overlapMinutes,
  });
}

/// Danh sách chip chọn nhanh thực tế cho quán F&B Việt Nam.
const List<ShiftPresetOption> kSingleShiftPresets = [
  ShiftPresetOption(
    name: 'Ca Sáng',
    startHour: 7,
    endHour: 12,
    color: '#0EA5E9',
    description: 'Mở quán & đón khách sáng (5 giờ)',
  ),
  ShiftPresetOption(
    name: 'Ca Chiều',
    startHour: 12,
    endHour: 17,
    color: '#F59E0B',
    description: 'Trực trưa – chiều (5 giờ)',
  ),
  ShiftPresetOption(
    name: 'Ca Tối',
    startHour: 17,
    endHour: 22,
    color: '#8B5CF6',
    description: 'Cao điểm tối & đóng quán (5 giờ)',
  ),
  ShiftPresetOption(
    name: 'Ca Hành chính',
    startHour: 8,
    endHour: 17,
    color: '#10B981',
    description: 'Full-time ban ngày (9 giờ)',
  ),
  ShiftPresetOption(
    name: 'Ca Cả ngày',
    startHour: 8,
    endHour: 22,
    color: '#F97316',
    description: 'Trực xuyên suốt mở – đóng quán',
  ),
  ShiftPresetOption(
    name: 'Ca Khuya',
    startHour: 22,
    endHour: 6,
    color: '#1C2151',
    description: 'Quán đêm / mở 24/7 (qua đêm)',
  ),
];

/// 4 bộ mẫu chia ca F&B phổ biến nhất để áp dụng nhanh trong 1 chạm.
const List<FnbShiftTemplatePack> kFnbShiftTemplatePacks = [
  FnbShiftTemplatePack(
    id: 'cafe_3_shifts',
    title: 'Quán cà phê / Trà sữa · 3 ca',
    subtitle: 'Phổ biến nhất cho nhân viên part-time xoay ca 5 tiếng/ca',
    badge: 'Phổ biến',
    shifts: [
      ShiftPresetOption(
        name: 'Ca Sáng',
        startHour: 7,
        endHour: 12,
        color: '#0EA5E9',
        description: '07:00 – 12:00',
      ),
      ShiftPresetOption(
        name: 'Ca Chiều',
        startHour: 12,
        endHour: 17,
        color: '#F59E0B',
        description: '12:00 – 17:00',
      ),
      ShiftPresetOption(
        name: 'Ca Tối',
        startHour: 17,
        endHour: 22,
        color: '#8B5CF6',
        description: '17:00 – 22:00',
      ),
    ],
  ),
  FnbShiftTemplatePack(
    id: 'small_shop_2_shifts',
    title: 'Quán nhỏ · 2 ca tiêu chuẩn',
    subtitle: 'Gọn nhẹ 8 tiếng/ca, ít phải đổi ca trong ngày',
    badge: '8h / ca',
    shifts: [
      ShiftPresetOption(
        name: 'Ca Sáng',
        startHour: 7,
        endHour: 15,
        color: '#0EA5E9',
        description: '07:00 – 15:00',
      ),
      ShiftPresetOption(
        name: 'Ca Chiều – Tối',
        startHour: 15,
        endHour: 23,
        color: '#8B5CF6',
        description: '15:00 – 23:00',
      ),
    ],
  ),
  FnbShiftTemplatePack(
    id: 'restaurant_split',
    title: 'Quán ăn / Nhà hàng · Ca gãy',
    subtitle: 'Tập trung hai khung đông khách trưa & tối, nghỉ giữa buổi',
    badge: 'Ca gãy',
    shifts: [
      ShiftPresetOption(
        name: 'Ca Trưa',
        startHour: 9,
        endHour: 14,
        color: '#10B981',
        description: '09:00 – 14:00',
      ),
      ShiftPresetOption(
        name: 'Ca Tối',
        startHour: 16,
        startMinute: 30,
        endHour: 22,
        color: '#F97316',
        description: '16:30 – 22:00',
      ),
    ],
  ),
  FnbShiftTemplatePack(
    id: 'open_247',
    title: 'Quán 24/7 / Bida đêm · 3 ca xoay vòng',
    subtitle: 'Phủ trọn 24 giờ mỗi ngày, có ca đêm qua ngày hôm sau',
    badge: '24/7',
    shifts: [
      ShiftPresetOption(
        name: 'Ca Sáng',
        startHour: 6,
        endHour: 14,
        color: '#0EA5E9',
        description: '06:00 – 14:00',
      ),
      ShiftPresetOption(
        name: 'Ca Chiều',
        startHour: 14,
        endHour: 22,
        color: '#F59E0B',
        description: '14:00 – 22:00',
      ),
      ShiftPresetOption(
        name: 'Ca Đêm',
        startHour: 22,
        endHour: 6,
        color: '#1C2151',
        description: '22:00 – 06:00 (qua đêm)',
      ),
    ],
  ),
];

/// Định dạng giờ 24h luôn có 2 chữ số: "07:00", "16:30".
String formatTime24(int hour, int minute) {
  final h = hour.clamp(0, 23).toString().padLeft(2, '0');
  final m = minute.clamp(0, 59).toString().padLeft(2, '0');
  return '$h:$m';
}

/// Kiểm tra ca có vắt qua nửa đêm (00:00 sang ngày hôm sau) không.
bool isOvernightShift(int startHour, int startMinute, int endHour, int endMinute) {
  final startMins = startHour * 60 + startMinute;
  final endMins = endHour * 60 + endMinute;
  return endMins < startMins;
}

/// Tính tổng thời lượng ca theo phút. Trả 0 nếu giờ bắt đầu trùng giờ kết thúc.
int shiftDurationMinutes(
  int startHour,
  int startMinute,
  int endHour,
  int endMinute,
) {
  final startMins = startHour * 60 + startMinute;
  final endMins = endHour * 60 + endMinute;
  if (startMins == endMins) return 0;
  if (endMins > startMins) return endMins - startMins;
  return (1440 - startMins) + endMins;
}

/// Hiển thị thời lượng gọn bằng tiếng Việt: "5 giờ", "5 giờ 30 phút", "45 phút".
String formatShiftDuration(int totalMinutes) {
  if (totalMinutes <= 0) return '0 phút';
  final hours = totalMinutes ~/ 60;
  final mins = totalMinutes % 60;
  if (hours == 0) return '$mins phút';
  if (mins == 0) return '$hours giờ';
  return '$hours giờ $mins phút';
}

/// Hiển thị thời lượng siêu gọn cho badge: "5h", "5h30", "45p".
String formatShiftDurationCompact(int totalMinutes) {
  if (totalMinutes <= 0) return '0p';
  final hours = totalMinutes ~/ 60;
  final mins = totalMinutes % 60;
  if (hours == 0) return '${mins}p';
  if (mins == 0) return '${hours}h';
  return '${hours}h${mins.toString().padLeft(2, '0')}';
}

/// Cộng thêm số phút vào mốc (hour, minute), tự vòng qua 24h (00:00).
({int hour, int minute}) addMinutesToTime(
  int startHour,
  int startMinute,
  int deltaMinutes,
) {
  final total = ((startHour * 60 + startMinute + deltaMinutes) % 1440 + 1440) % 1440;
  return (hour: total ~/ 60, minute: total % 60);
}

/// Tách các ca thành đoạn [0..1440] để vẽ thanh timeline 24 giờ.
/// Ca qua đêm (VD 22:00–06:00) được tách thành 2 đoạn: [1320..1440] và [0..360].
List<ShiftTimelineSegment> buildTimelineSegments(List<ShiftConfig> shifts) {
  final segments = <ShiftTimelineSegment>[];
  for (final s in shifts) {
    final start = (s.startHour * 60 + s.startMinute).clamp(0, 1440);
    final end = (s.endHour * 60 + s.endMinute).clamp(0, 1440);
    if (start == end) continue;
    if (start < end) {
      segments.add(
        ShiftTimelineSegment(
          shift: s,
          startMinuteOfDay: start,
          endMinuteOfDay: end,
        ),
      );
    } else {
      if (start < 1440) {
        segments.add(
          ShiftTimelineSegment(
            shift: s,
            startMinuteOfDay: start,
            endMinuteOfDay: 1440,
          ),
        );
      }
      if (end > 0) {
        segments.add(
          ShiftTimelineSegment(
            shift: s,
            startMinuteOfDay: 0,
            endMinuteOfDay: end,
          ),
        );
      }
    }
  }
  return segments;
}

/// Tổng số phút trong 24h được ít nhất 1 ca bao phủ (không đếm trùng phần giao nhau).
int totalCoveredMinutesInDay(List<ShiftConfig> shifts) {
  final intervals = buildTimelineSegments(shifts)
      .map((e) => (e.startMinuteOfDay, e.endMinuteOfDay))
      .toList()
    ..sort((a, b) => a.$1.compareTo(b.$1));
  if (intervals.isEmpty) return 0;

  var total = 0;
  var curStart = intervals.first.$1;
  var curEnd = intervals.first.$2;
  for (final iv in intervals.skip(1)) {
    if (iv.$1 <= curEnd) {
      if (iv.$2 > curEnd) curEnd = iv.$2;
    } else {
      total += curEnd - curStart;
      curStart = iv.$1;
      curEnd = iv.$2;
    }
  }
  total += curEnd - curStart;
  return total;
}

/// Phát hiện các cặp ca có thời gian giao nhau (tính tổng số phút giao nhau trong ngày).
List<ShiftOverlapInfo> detectShiftOverlaps(List<ShiftConfig> shifts) {
  final overlaps = <ShiftOverlapInfo>[];
  for (var i = 0; i < shifts.length; i++) {
    final segsA = buildTimelineSegments([shifts[i]]);
    for (var j = i + 1; j < shifts.length; j++) {
      final segsB = buildTimelineSegments([shifts[j]]);
      var overlap = 0;
      for (final a in segsA) {
        for (final b in segsB) {
          final start =
              a.startMinuteOfDay > b.startMinuteOfDay
                  ? a.startMinuteOfDay
                  : b.startMinuteOfDay;
          final end =
              a.endMinuteOfDay < b.endMinuteOfDay
                  ? a.endMinuteOfDay
                  : b.endMinuteOfDay;
          if (end > start) overlap += end - start;
        }
      }
      if (overlap > 0) {
        overlaps.add(
          ShiftOverlapInfo(
            first: shifts[i],
            second: shifts[j],
            overlapMinutes: overlap,
          ),
        );
      }
    }
  }
  return overlaps;
}

/// Kiểm tra một khung giờ dự kiến có giao nhau với danh sách ca hiện có nào không.
List<ShiftOverlapInfo> findOverlapsForDraft({
  required List<ShiftConfig> existingShifts,
  String? editingShiftId,
  required String draftName,
  required int startHour,
  required int startMinute,
  required int endHour,
  required int endMinute,
}) {
  if (shiftDurationMinutes(startHour, startMinute, endHour, endMinute) <= 0) {
    return const [];
  }
  final draft = ShiftConfig(
    id: editingShiftId ?? '__draft__',
    storeId: '',
    name: draftName.trim().isEmpty ? 'Ca này' : draftName.trim(),
    startHour: startHour,
    startMinute: startMinute,
    endHour: endHour,
    endMinute: endMinute,
  );
  final others = existingShifts.where((s) => s.id != editingShiftId).toList();
  final draftSegs = buildTimelineSegments([draft]);
  final results = <ShiftOverlapInfo>[];
  for (final other in others) {
    final otherSegs = buildTimelineSegments([other]);
    var overlap = 0;
    for (final a in draftSegs) {
      for (final b in otherSegs) {
        final start =
            a.startMinuteOfDay > b.startMinuteOfDay
                ? a.startMinuteOfDay
                : b.startMinuteOfDay;
        final end =
            a.endMinuteOfDay < b.endMinuteOfDay
                ? a.endMinuteOfDay
                : b.endMinuteOfDay;
        if (end > start) overlap += end - start;
      }
    }
    if (overlap > 0) {
      results.add(
        ShiftOverlapInfo(first: draft, second: other, overlapMinutes: overlap),
      );
    }
  }
  return results;
}
