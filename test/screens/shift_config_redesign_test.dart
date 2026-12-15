import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quannho_pos/core/services/staff_service.dart'
    show ShiftConfig, StaffMember;
import 'package:quannho_pos/core/utils/shift_schedule_utils.dart';
import 'package:quannho_pos/screens/shift_schedule_widgets.dart';
import 'package:quannho_pos/shared/widgets/fnb_time_picker_sheet.dart';

void main() {
  Future<void> pumpViewport(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('FnbTimePickerSheet — modern 24h picker (Mobile & Tablet/PC)', () {
    testWidgets(
      'Mobile (390x844): quick duration chips, ±15p stepper, 1-tap presets & confirm',
      (tester) async {
        TimeOfDay? result;
        await pumpViewport(
          tester,
          Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showFnbTimePicker(
                    context: ctx,
                    initialTime: const TimeOfDay(hour: 12, minute: 0),
                    title: 'Giờ kết thúc ca',
                    subtitle: 'Chọn giờ đóng ca',
                    isEndPicker: true,
                    referenceStartTime: const TimeOfDay(hour: 7, minute: 0),
                  );
                },
                child: const Text('Open Picker'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Picker'));
        await tester.pumpAndSettle();

        expect(find.text('Giờ kết thúc ca'), findsOneWidget);
        expect(find.text('07:00 → 12:00 · 5 giờ'), findsOneWidget);

        // Tap +15p stepper -> 12:15
        await tester.tap(find.byKey(const ValueKey('time_picker_plus_15')));
        await tester.pumpAndSettle();
        expect(find.text('12:15'), findsOneWidget);

        // Tap quick duration chip "+8h (15:00)"
        final dur8 = find.text('+8h (15:00)');
        await tester.ensureVisible(dur8);
        await tester.pumpAndSettle();
        await tester.tap(dur8);
        await tester.pumpAndSettle();
        expect(find.text('07:00 → 15:00 · 8 giờ'), findsOneWidget);

        // Tap popular 1-tap time "06:00" -> overnight preview (+1 ngày)
        final nightChip = find.text('06:00').last;
        await tester.ensureVisible(nightChip);
        await tester.pumpAndSettle();
        await tester.tap(nightChip);
        await tester.pumpAndSettle();
        expect(find.textContaining('qua đêm +1 ngày'), findsOneWidget);

        // Tap popular time "22:00" & confirm
        final end22 = find.text('22:00').last;
        await tester.ensureVisible(end22);
        await tester.pumpAndSettle();
        await tester.tap(end22);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('time_picker_confirm_btn')));
        await tester.pumpAndSettle();

        expect(result, const TimeOfDay(hour: 22, minute: 0));
      },
    );

    testWidgets(
      'Tablet/PC (1024x768): dialog mode + manual keyboard typing & validation',
      (tester) async {
        TimeOfDay? result;
        await pumpViewport(
          tester,
          Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showFnbTimePicker(
                    context: ctx,
                    initialTime: const TimeOfDay(hour: 7, minute: 0),
                    title: 'Giờ bắt đầu ca',
                    pairedEndTime: const TimeOfDay(hour: 12, minute: 0),
                  );
                },
                child: const Text('Open Picker'),
              ),
            ),
          ),
          size: const Size(1024, 768),
        );

        await tester.tap(find.text('Open Picker'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);

        // Switch to manual typing mode ("Nhập số")
        await tester.tap(find.text('Nhập số'));
        await tester.pumpAndSettle();

        final hourInput = find.byKey(const ValueKey('time_picker_hour_input'));
        final minInput = find.byKey(const ValueKey('time_picker_minute_input'));
        expect(hourInput, findsOneWidget);
        expect(minInput, findsOneWidget);

        // Invalid hour -> inline error & confirm disabled
        await tester.enterText(hourInput, '25');
        await tester.pumpAndSettle();
        expect(find.text('Giờ phải từ 00 đến 23'), findsOneWidget);

        // Valid 07:45 -> confirm succeeds
        await tester.enterText(hourInput, '07');
        await tester.enterText(minInput, '45');
        await tester.pumpAndSettle();
        expect(find.text('Giờ phải từ 00 đến 23'), findsNothing);

        await tester.tap(find.byKey(const ValueKey('time_picker_confirm_btn')));
        await tester.pumpAndSettle();
        expect(result, const TimeOfDay(hour: 7, minute: 45));
      },
    );
  });

  group('ShiftScheduleWidgets — timeline, ! hints, F&B packs & multi-assign', () {
    const sampleShifts = [
      ShiftConfig(
        id: 's1',
        storeId: 'st1',
        name: 'Ca Sáng',
        startHour: 7,
        endHour: 12,
        color: '#0EA5E9',
      ),
      ShiftConfig(
        id: 's2',
        storeId: 'st1',
        name: 'Ca Chiều',
        startHour: 12,
        endHour: 17,
        color: '#F59E0B',
      ),
      ShiftConfig(
        id: 's3',
        storeId: 'st1',
        name: 'Ca Tối',
        startHour: 16,
        endHour: 22,
        color: '#8B5CF6',
      ),
    ];

    testWidgets(
      'ShiftTimelineOverviewBar & ShiftDraftTimelinePreview render cleanly on 360px phone',
      (tester) async {
        await pumpViewport(
          tester,
          SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                ShiftTimelineOverviewBar(
                  shifts: sampleShifts,
                  now: DateTime(2026, 12, 11, 9, 30),
                  unassignedStaffCount: 2,
                ),
                const SizedBox(height: 12),
                const ShiftDraftTimelinePreview(
                  startHour: 22,
                  startMinute: 0,
                  endHour: 6,
                  endMinute: 0,
                  accentColor: Color(0xFF1C2151),
                ),
                const SizedBox(height: 12),
                const ShiftDraftTimelinePreview(
                  startHour: 8,
                  startMinute: 0,
                  endHour: 8,
                  endMinute: 0,
                  accentColor: Color(0xFF0EA5E9),
                ),
              ],
            ),
          ),
          size: const Size(360, 800),
        );

        expect(find.text('Độ phủ ca trong ngày (24h)'), findsOneWidget);
        expect(find.text('Phủ 15 giờ/ngày'), findsOneWidget);
        expect(find.textContaining('Đang chạy (09:30): Ca Sáng'), findsOneWidget);
        expect(find.text('2 NV chưa xếp ca'), findsOneWidget);
        expect(find.textContaining('Giao ca: Ca Chiều & Ca Tối'), findsOneWidget);
        expect(
          find.text('Thời lượng: 8 giờ · Qua đêm (+1 ngày)'),
          findsOneWidget,
        );
        expect(
          find.text('Giờ bắt đầu và kết thúc đang trùng nhau'),
          findsOneWidget,
        );
      },
    );

    testWidgets('ShiftInfoHintButton opens ! guidance sheet and dismisses cleanly', (
      tester,
    ) async {
      await pumpViewport(
        tester,
        const Center(
          child: ShiftInfoHintButton(
            title: 'Khung giờ & Ca làm việc',
            whatIsIt: 'Chia giờ hoạt động trong ngày thành các ca.',
            tip: 'Chọn mẫu 3 ca F&B.',
          ),
        ),
      );

      await tester.tap(find.text('!'));
      await tester.pumpAndSettle();
      expect(find.text('Cái này là gì?'), findsOneWidget);
      expect(find.text('Gợi ý nên chỉnh'), findsOneWidget);
      await tester.tap(find.text('Đã hiểu'));
      await tester.pumpAndSettle();
      expect(find.text('Cái này là gì?'), findsNothing);
    });

    testWidgets('showFnbShiftTemplatePicker returns selected F&B template pack', (
      tester,
    ) async {
      FnbShiftTemplatePack? pickedPack;
      await pumpViewport(
        tester,
        Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () async {
                pickedPack = await showFnbShiftTemplatePicker(
                  context: ctx,
                  existingShiftCount: 3,
                );
              },
              child: const Text('Open Packs'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Packs'));
      await tester.pumpAndSettle();

      expect(find.text('Mẫu chia ca F&B thực tế'), findsOneWidget);
      expect(find.text('Quán cà phê / Trà sữa · 3 ca'), findsOneWidget);
      expect(find.text('Quán nhỏ · 2 ca tiêu chuẩn'), findsOneWidget);

      await tester.tap(find.text('Quán nhỏ · 2 ca tiêu chuẩn'));
      await tester.pumpAndSettle();
      expect(pickedPack?.id, 'small_shop_2_shifts');
      expect(pickedPack?.shifts.length, 2);
    });

    testWidgets(
      'showMultiStaffShiftAssignSheet groups staff cleanly, warns on moving from other shift, excludes owner',
      (tester) async {
        const staff = <StaffMember>[
          StaffMember(
            userId: 'u_owner',
            name: 'Chủ Quán',
            phone: '0900',
            role: 'owner',
            isOwner: true,
            hourlyRate: 0,
            baseSalary: 0,
            jobDesc: '',
            isClockedIn: false,
          ),
          StaffMember(
            userId: 'u1',
            name: 'Trần Tuấn Khanh',
            phone: '0901',
            role: 'Nhân viên',
            isOwner: false,
            hourlyRate: 28000,
            baseSalary: 0,
            jobDesc: '',
            isClockedIn: false,
            shiftConfigId: 's1',
          ),
          StaffMember(
            userId: 'u2',
            name: 'Nguyễn Thanh Dương',
            phone: '0902',
            role: 'Quản lý nhà hàng',
            isOwner: false,
            hourlyRate: 0,
            baseSalary: 8000000,
            jobDesc: '',
            isClockedIn: false,
          ),
          StaffMember(
            userId: 'u3',
            name: 'Lê Minh Anh',
            phone: '0903',
            role: 'Thu ngân',
            isOwner: false,
            hourlyRate: 25000,
            baseSalary: 0,
            jobDesc: '',
            isClockedIn: false,
            shiftConfigId: 's2',
          ),
        ];
        final shiftsById = {for (final s in sampleShifts) s.id: s};
        Set<String>? result;

        await pumpViewport(
          tester,
          Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showMultiStaffShiftAssignSheet(
                    context: ctx,
                    shift: sampleShifts[0],
                    allStaff: staff,
                    shiftsById: shiftsById,
                  );
                },
                child: const Text('Assign Staff'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Assign Staff'));
        await tester.pumpAndSettle();

        // Owner excluded
        expect(find.text('Chủ Quán'), findsNothing);
        // 3 clear groups rendered
        expect(find.text('Trong Ca Sáng (1)'), findsOneWidget);
        expect(find.text('Chưa xếp ca (1)'), findsOneWidget);
        expect(find.text('Đang ở ca khác (1)'), findsOneWidget);
        expect(
          find.text('Đang ở: Ca Chiều → chuyển sang ca này'),
          findsOneWidget,
        );

        // Select unassigned staff u2 + move u3 from Ca Chiều
        await tester.tap(find.text('Nguyễn Thanh Dương'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lê Minh Anh'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Lưu phân ca (3 nhân viên)'));
        await tester.pumpAndSettle();

        expect(result, {'u1', 'u2', 'u3'});
      },
    );
  });
}
