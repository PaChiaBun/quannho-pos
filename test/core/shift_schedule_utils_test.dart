import 'package:flutter_test/flutter_test.dart';
import 'package:quannho_pos/core/services/staff_service.dart'
    show ShiftConfig, ShiftRecord;
import 'package:quannho_pos/core/utils/shift_schedule_utils.dart';
import 'package:quannho_pos/modules/tinhluong/repository/staff_salary_config_repository.dart';
import 'package:quannho_pos/modules/tinhluong/repository/tinhluong_repository.dart';

void main() {
  group('shift_schedule_utils — duration, overnight & formatting', () {
    test('calculates normal, half-hour, overnight, and zero durations', () {
      expect(shiftDurationMinutes(7, 0, 12, 0), 300);
      expect(isOvernightShift(7, 0, 12, 0), isFalse);

      expect(shiftDurationMinutes(16, 30, 22, 0), 330);
      expect(formatShiftDuration(330), '5 giờ 30 phút');
      expect(formatShiftDurationCompact(330), '5h30');

      expect(shiftDurationMinutes(22, 0, 6, 0), 480);
      expect(isOvernightShift(22, 0, 6, 0), isTrue);
      expect(formatShiftDuration(480), '8 giờ');
      expect(formatShiftDurationCompact(480), '8h');

      expect(shiftDurationMinutes(8, 0, 8, 0), 0);
      expect(isOvernightShift(8, 0, 8, 0), isFalse);
      expect(formatShiftDuration(45), '45 phút');
      expect(formatShiftDurationCompact(45), '45p');
    });

    test('formatTime24 pads single digits and clamps out-of-range inputs', () {
      expect(formatTime24(7, 5), '07:05');
      expect(formatTime24(0, 0), '00:00');
      expect(formatTime24(23, 59), '23:59');
    });

    test('addMinutesToTime wraps cleanly forward and backward across midnight', () {
      final forward = addMinutesToTime(22, 0, 8 * 60);
      expect(forward.hour, 6);
      expect(forward.minute, 0);

      final backward = addMinutesToTime(0, 5, -15);
      expect(backward.hour, 23);
      expect(backward.minute, 50);

      final normal = addMinutesToTime(7, 30, 5 * 60);
      expect(normal.hour, 12);
      expect(normal.minute, 30);
    });
  });

  group('shift_schedule_utils — timeline segments, coverage & overlaps', () {
    const morning = ShiftConfig(
      id: 's1',
      storeId: 'st1',
      name: 'Ca Sáng',
      startHour: 7,
      endHour: 12,
    );
    const afternoon = ShiftConfig(
      id: 's2',
      storeId: 'st1',
      name: 'Ca Chiều',
      startHour: 12,
      endHour: 17,
    );
    const evening = ShiftConfig(
      id: 's3',
      storeId: 'st1',
      name: 'Ca Tối',
      startHour: 17,
      endHour: 22,
    );
    const night = ShiftConfig(
      id: 's4',
      storeId: 'st1',
      name: 'Ca Đêm',
      startHour: 22,
      endHour: 6,
    );

    test('splits overnight shift into two segments and computes coverage accurately', () {
      final segs = buildTimelineSegments([night]);
      expect(segs.length, 2);
      expect(segs[0].startMinuteOfDay, 22 * 60);
      expect(segs[0].endMinuteOfDay, 24 * 60);
      expect(segs[1].startMinuteOfDay, 0);
      expect(segs[1].endMinuteOfDay, 6 * 60);

      expect(totalCoveredMinutesInDay([morning, afternoon, evening]), 15 * 60);

      const full24 = [
        ShiftConfig(id: 'a', storeId: 'st1', name: 'Sáng', startHour: 6, endHour: 14),
        ShiftConfig(id: 'b', storeId: 'st1', name: 'Chiều', startHour: 14, endHour: 22),
        ShiftConfig(id: 'c', storeId: 'st1', name: 'Đêm', startHour: 22, endHour: 6),
      ];
      expect(totalCoveredMinutesInDay(full24), 1440);
    });

    test('does not flag touching shifts as overlap, detects genuine overlaps & excludes self', () {
      expect(detectShiftOverlaps([morning, afternoon, evening]), isEmpty);

      const peakEvening = ShiftConfig(
        id: 's_peak',
        storeId: 'st1',
        name: 'Ca Tối Cao Điểm',
        startHour: 16,
        endHour: 22,
      );
      final overlaps = detectShiftOverlaps([afternoon, peakEvening]);
      expect(overlaps.length, 1);
      expect(overlaps.first.overlapMinutes, 60);

      // Coverage merges overlapping ranges instead of double-counting (12:00..22:00 = 10h)
      expect(totalCoveredMinutesInDay([afternoon, peakEvening]), 600);

      // Editing an existing shift ignores self-overlap
      final draftOverlaps = findOverlapsForDraft(
        existingShifts: [morning, afternoon, evening],
        editingShiftId: afternoon.id,
        draftName: 'Ca Chiều',
        startHour: 12,
        startMinute: 0,
        endHour: 17,
        endMinute: 0,
      );
      expect(draftOverlaps, isEmpty);

      final draftWithOverlap = findOverlapsForDraft(
        existingShifts: [morning, afternoon, evening],
        editingShiftId: evening.id,
        draftName: 'Ca Tối',
        startHour: 16,
        startMinute: 0,
        endHour: 22,
        endMinute: 0,
      );
      expect(draftWithOverlap.length, 1);
      expect(draftWithOverlap.first.second.id, afternoon.id);
      expect(draftWithOverlap.first.overlapMinutes, 60);
    });
  });

  group('F&B realistic presets & template packs', () {
    test('every single preset and template pack has realistic non-zero hours', () {
      expect(kSingleShiftPresets.length, greaterThanOrEqualTo(5));
      final eveningPreset = kSingleShiftPresets.firstWhere(
        (p) => p.name == 'Ca Tối',
      );
      expect(eveningPreset.startHour, 17);
      expect(eveningPreset.endHour, 22);
      expect(eveningPreset.isOvernight, isFalse);

      for (final p in kSingleShiftPresets) {
        expect(p.durationMinutes, greaterThan(0));
      }

      expect(kFnbShiftTemplatePacks.length, 4);
      for (final pack in kFnbShiftTemplatePacks) {
        expect(pack.shifts, isNotEmpty);
        for (final s in pack.shifts) {
          expect(s.durationMinutes, greaterThan(0));
        }
      }
    });
  });

  group('computeShiftAutoCutoff & ShiftRecord auto-close guards', () {
    const morningShift = ShiftConfig(
      id: 'am',
      storeId: 'st1',
      name: 'Ca Sáng',
      startHour: 7,
      endHour: 12,
    );
    const nightShift = ShiftConfig(
      id: 'nt',
      storeId: 'st1',
      name: 'Ca Đêm',
      startHour: 22,
      endHour: 6,
    );

    test('matches assigned daytime shift -> trigger end+2h, cut at scheduled end', () {
      final res = computeShiftAutoCutoff(
        clockInLocal: DateTime(2026, 12, 11, 6, 55),
        nowLocal: DateTime(2026, 12, 11, 14, 30),
        assignedShift: morningShift,
      );
      expect(res.matchedShiftName, 'Ca Sáng');
      expect(res.triggerAt, DateTime(2026, 12, 11, 14, 0));
      expect(res.autoClockOut, DateTime(2026, 12, 11, 12, 0));
      expect(res.isStaleAt(DateTime(2026, 12, 11, 13, 59)), isFalse);
      expect(res.isStaleAt(DateTime(2026, 12, 11, 14, 0)), isTrue);
    });

    test('falls back to 14h cap / +8h when staff works off-shift', () {
      final res = computeShiftAutoCutoff(
        clockInLocal: DateTime(2026, 12, 11, 17, 0),
        nowLocal: DateTime(2026, 12, 12, 8, 0),
        assignedShift: morningShift,
      );
      expect(res.matchedShiftName, isNull);
      expect(res.triggerAt, DateTime(2026, 12, 12, 7, 0));
      expect(res.autoClockOut, DateTime(2026, 12, 12, 1, 0));
    });

    test('handles overnight shift (before and after midnight clock-in)', () {
      final beforeMid = computeShiftAutoCutoff(
        clockInLocal: DateTime(2026, 12, 11, 21, 50),
        nowLocal: DateTime(2026, 12, 12, 9, 0),
        assignedShift: nightShift,
      );
      expect(beforeMid.matchedShiftName, 'Ca Đêm');
      expect(beforeMid.triggerAt, DateTime(2026, 12, 12, 8, 0));
      expect(beforeMid.autoClockOut, DateTime(2026, 12, 12, 6, 0));

      final afterMid = computeShiftAutoCutoff(
        clockInLocal: DateTime(2026, 12, 12, 0, 30),
        nowLocal: DateTime(2026, 12, 12, 9, 0),
        assignedShift: nightShift,
      );
      expect(afterMid.matchedShiftName, 'Ca Đêm');
      expect(afterMid.triggerAt, DateTime(2026, 12, 12, 8, 0));
      expect(afterMid.autoClockOut, DateTime(2026, 12, 12, 6, 0));
    });

    test('ShiftRecord flags stale open shifts, auto-closed shifts & restores pay on manager override', () {
      final staleOpen = ShiftRecord(
        id: 'open1',
        userId: 'u1',
        userName: 'An',
        clockIn: DateTime.now().subtract(const Duration(hours: 20)),
        clockOut: null,
        source: 'manual',
        note: '',
      );
      expect(staleOpen.isStaleOpen, isTrue);
      expect(staleOpen.checkIsForgotClockout, isTrue);

      final autoClosed = ShiftRecord(
        id: 'auto1',
        userId: 'u1',
        userName: 'An',
        clockIn: DateTime(2026, 12, 10, 7, 0),
        clockOut: DateTime(2026, 12, 10, 12, 0),
        source: 'manual',
        note: '[Hệ thống tự cắt công lúc 12:00 10/12 theo Ca Sáng do quên ra ca]',
        isForgotClockout: true,
        autoClosedAt: DateTime(2026, 12, 10, 14, 0),
      );
      expect(autoClosed.isAutoClosed, isTrue);
      expect(autoClosed.checkIsForgotClockout, isTrue);

      const cfg = StaffSalaryConfig(
        id: 'cfg1',
        storeId: 'st1',
        userId: 'u1',
        staffName: 'An',
        role: 'Nhân viên',
        salaryMode: 'M1',
        baseSalary: 0,
        hourlyRate: 30000,
        dailyRate: 0,
        expectedDays: 26,
        deductionPerLate: 50000,
        otThresholdHours: 8,
        otMultiplier: 1.5,
      );
      final penalized = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: autoClosed,
        config: cfg,
      );
      // 5h * 30.000 = 150.000 -> -50% = 75.000
      expect(penalized.regularPay, 150000);
      expect(penalized.netPay, 75000);
      expect(
        penalized.penaltyReasons.any((r) => r.contains('Hệ thống tự cắt ca')),
        isTrue,
      );

      final overridden = autoClosed.copyWith(
        clockOut: DateTime(2026, 12, 10, 13, 0),
        isManagerOverridden: true,
        isForgotClockout: false,
        overrideReason: 'Đã xác nhận camera',
        overrideBy: 'Chủ quán',
      );
      expect(overridden.checkIsForgotClockout, isFalse);
      final restored = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: overridden,
        config: cfg,
      );
      // 6h * 30.000 = 180.000 (100% restored!)
      expect(restored.netPay, 180000);
    });
  });
}
