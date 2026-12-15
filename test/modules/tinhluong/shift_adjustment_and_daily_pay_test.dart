import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quannho_pos/core/services/staff_service.dart';
import 'package:quannho_pos/modules/tinhluong/repository/staff_salary_config_repository.dart';
import 'package:quannho_pos/modules/tinhluong/repository/tinhluong_repository.dart';
import 'package:quannho_pos/screens/shift_adjustment_sheets.dart';

StaffSalaryConfig _hourlyConfig({
  double hourlyRate = 25000,
  double otThreshold = 8.0,
  double otMultiplier = 1.5,
  double deductionPerLate = 50000,
}) => StaffSalaryConfig(
  id: 'cfg-1',
  storeId: 'store-1',
  userId: 'u-1',
  staffName: 'Nguyễn Văn A',
  role: 'Phục vụ',
  salaryMode: 'M1',
  baseSalary: 0,
  hourlyRate: hourlyRate,
  dailyRate: 0,
  expectedDays: 26,
  deductionPerLate: deductionPerLate,
  otThresholdHours: otThreshold,
  otMultiplier: otMultiplier,
);

void main() {
  group('Shift time adjustment (+ / - minutes) & billable hours', () {
    test('adds +30 minutes and increases shift earnings with reason', () {
      final cfg = _hourlyConfig(hourlyRate: 30000);
      final shift = ShiftRecord(
        id: 'sh-1',
        userId: 'u-1',
        userName: 'Nguyễn Văn A',
        clockIn: DateTime(2026, 12, 13, 8, 0),
        clockOut: DateTime(2026, 12, 13, 14, 0), // 6h gốc
        timeAdjustmentMinutes: 30, // +30p quản lý cộng
        lastAdjustedByName: 'Chủ quán An',
        lastAdjustmentReason: 'Hỗ trợ dọn kho cuối ca',
        source: 'manual',
        note: '',
      );

      expect(shift.billableMinutes, 390);
      expect(shift.billableDurationStr, '6h30');
      expect(shift.adjustmentMinutesLabel, '+30p');

      final res = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: shift,
        config: cfg,
      );
      expect(res.totalHours, closeTo(6.5, 0.001));
      expect(res.regularPay, closeTo(195000, 1));
      expect(res.netPay, closeTo(195000, 1));
      expect(
        res.bonusReasons.any(
          (r) => r.contains('+30p') && r.contains('Hỗ trợ dọn kho cuối ca'),
        ),
        isTrue,
      );
    });

    test('subtracts -45 minutes and decreases shift earnings with reason', () {
      final cfg = _hourlyConfig(hourlyRate: 20000);
      final shift = ShiftRecord(
        id: 'sh-2',
        userId: 'u-1',
        userName: 'Nguyễn Văn A',
        clockIn: DateTime(2026, 12, 13, 8, 0),
        clockOut: DateTime(2026, 12, 13, 14, 0), // 6h gốc
        timeAdjustmentMinutes: -45, // -45p
        lastAdjustedByName: 'Quản lý Bình',
        lastAdjustmentReason: 'Ra ngoài việc riêng 45 phút',
        source: 'manual',
        note: '',
      );

      expect(shift.billableMinutes, 315);
      expect(shift.billableDurationStr, '5h15');
      expect(shift.adjustmentMinutesLabel, '-45p');

      final res = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: shift,
        config: cfg,
      );
      expect(res.totalHours, closeTo(5.25, 0.001));
      expect(res.netPay, closeTo(105000, 1));
      expect(
        res.penaltyReasons.any(
          (r) => r.contains('-45p') && r.contains('Ra ngoài việc riêng'),
        ),
        isTrue,
      );
    });

    test('clamps billable duration safely to 0 when subtraction exceeds raw duration', () {
      final cfg = _hourlyConfig(hourlyRate: 25000);
      final shift = ShiftRecord(
        id: 'sh-3',
        userId: 'u-1',
        userName: 'Nguyễn Văn A',
        clockIn: DateTime(2026, 12, 13, 8, 0),
        clockOut: DateTime(2026, 12, 13, 9, 0),
        timeAdjustmentMinutes: -120,
        source: 'manual',
        note: '',
      );

      expect(shift.billableMinutes, 0);
      final res = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: shift,
        config: cfg,
      );
      expect(res.totalHours, 0);
      expect(res.netPay, 0);
    });
  });

  group('Running (LIVE) shift daily pay calculation', () {
    test('returns 0 for open shift by default, and live pay when includeRunningShift=true', () {
      final cfg = _hourlyConfig(hourlyRate: 30000);
      final clockIn = DateTime(2026, 12, 13, 8, 0);
      final now = DateTime(2026, 12, 13, 12, 0); // đang làm được 4h
      final shift = ShiftRecord(
        id: 'sh-live',
        userId: 'u-1',
        userName: 'Nguyễn Văn A',
        clockIn: clockIn,
        clockOut: null,
        source: 'manual',
        note: '',
      );

      final closedOnly = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: shift,
        config: cfg,
        now: now,
      );
      expect(closedOnly.netPay, 0);
      expect(closedOnly.isRunningEstimate, isFalse);

      final live = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: shift,
        config: cfg,
        includeRunningShift: true,
        now: now,
      );
      expect(live.isRunningEstimate, isTrue);
      expect(live.totalHours, closeTo(4.0, 0.001));
      expect(live.netPay, closeTo(120000, 1));
    });

    test('does not compute infinite money for stale open shift >= 14h', () {
      final cfg = _hourlyConfig(hourlyRate: 30000);
      final clockIn = DateTime(2026, 12, 12, 8, 0);
      final now = DateTime(2026, 12, 13, 8, 0); // 24h treo quên chốt
      final shift = ShiftRecord(
        id: 'sh-stale',
        userId: 'u-1',
        userName: 'Nguyễn Văn A',
        clockIn: clockIn,
        clockOut: null,
        source: 'manual',
        note: '',
      );

      final live = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: shift,
        config: cfg,
        includeRunningShift: true,
        now: now,
      );
      expect(live.totalHours, 0);
      expect(live.netPay, 0);
      expect(
        live.penaltyReasons.any((r) => r.contains('14h')),
        isTrue,
      );
    });
  });

  group('Late penalty & waive late consistency', () {
    test('deducts late penalty from shift.isLate even without template, and respects lateWaived', () {
      final cfg = _hourlyConfig(hourlyRate: 25000, deductionPerLate: 50000);
      final lateShift = ShiftRecord(
        id: 'sh-late',
        userId: 'u-1',
        userName: 'Nguyễn Văn A',
        clockIn: DateTime(2026, 12, 13, 8, 20),
        clockOut: DateTime(2026, 12, 13, 16, 20), // 8h = 200k
        isLate: true,
        lateMinutes: 20,
        source: 'manual',
        note: '',
      );

      final penalized = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: lateShift,
        config: cfg,
      );
      expect(penalized.deductionLate, 50000);
      expect(penalized.netPay, 150000);

      final waived = TinhLuongRepository.calculateSingleShiftEarnings(
        shift: lateShift.copyWith(lateWaived: true),
        config: cfg,
      );
      expect(waived.deductionLate, 0);
      expect(waived.netPay, 200000);
      expect(
        waived.bonusReasons.any((r) => r.contains('miễn phạt đi muộn')),
        isTrue,
      );
    });
  });

  group('Attendance manager role & error helpers', () {
    test('recognizes Vietnamese and English manager/owner roles consistently', () {
      expect(
        StaffService.isAttendanceManagerRole(isOwner: true, role: 'cashier'),
        isTrue,
      );
      expect(
        StaffService.isAttendanceManagerRole(
          isOwner: false,
          role: 'Quản lý nhà hàng',
        ),
        isTrue,
      );
      expect(
        StaffService.isAttendanceManagerRole(isOwner: false, role: 'Quản lý ca'),
        isTrue,
      );
      expect(
        StaffService.isAttendanceManagerRole(isOwner: false, role: 'manager'),
        isTrue,
      );
      expect(
        StaffService.isAttendanceManagerRole(isOwner: false, role: 'Thu ngân'),
        isFalse,
      );
      expect(
        StaffService.isAttendanceManagerRole(isOwner: false, role: 'Phục vụ'),
        isFalse,
      );
    });

    test('maps server guard errors to clear Vietnamese messages', () {
      expect(
        StaffService.friendlyShiftError('SHIFT_PAYROLL_LOCKED: ...'),
        contains('đã duyệt hoặc đã trả'),
      );
      expect(
        StaffService.friendlyShiftError('SHIFT_MANAGER_ONLY: ...'),
        contains('Chỉ Chủ quán hoặc Quản lý'),
      );
      expect(
        StaffService.friendlyShiftError('SHIFT_REASON_REQUIRED: ...'),
        contains('nhập lý do'),
      );
      expect(
        StaffService.friendlyShiftError('SHIFT_NEGATIVE_DURATION: ...'),
        contains('nhỏ hơn 0 phút'),
      );
    });
  });

  group('ShiftAdjustmentTimeline widget transparency for staff', () {
    testWidgets('displays adjustment logs with actor, delta, and reason clearly', (
      tester,
    ) async {
      final shift = ShiftRecord(
        id: 'sh-log-1',
        userId: 'u-1',
        userName: 'Nguyễn Văn A',
        clockIn: DateTime(2026, 12, 13, 8, 0),
        clockOut: DateTime(2026, 12, 13, 16, 0),
        timeAdjustmentMinutes: 15,
        source: 'manual',
        note: '',
      );
      final logs = [
        ShiftAdjustmentLog(
          id: 'l-1',
          storeId: 's-1',
          shiftId: 'sh-log-1',
          userId: 'u-1',
          actionType: 'add_remove_minutes',
          deltaMinutes: 30,
          reason: 'Ở lại dọn kho giúp quán',
          adjustedByName: 'Chủ quán An',
          createdAt: DateTime(2026, 12, 13, 16, 15),
        ),
        ShiftAdjustmentLog(
          id: 'l-2',
          storeId: 's-1',
          shiftId: 'sh-log-1',
          userId: 'u-1',
          actionType: 'add_remove_minutes',
          deltaMinutes: -15,
          reason: 'Ra ngoài mua đồ cá nhân',
          adjustedByName: 'Quản lý Bình',
          createdAt: DateTime(2026, 12, 13, 17, 0),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ShiftAdjustmentTimeline(shift: shift, logs: logs),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Lịch sử điều chỉnh minh bạch'), findsOneWidget);
      expect(find.text('2 lượt'), findsOneWidget);
      expect(find.text('Cộng +30p'), findsOneWidget);
      expect(find.text('Trừ -15p'), findsOneWidget);
      expect(find.text('Bởi: Chủ quán An'), findsOneWidget);
      expect(find.text('Bởi: Quản lý Bình'), findsOneWidget);
      expect(find.text('Lý do: Ở lại dọn kho giúp quán'), findsOneWidget);
      expect(find.text('Lý do: Ra ngoài mua đồ cá nhân'), findsOneWidget);
    });
  });
}
