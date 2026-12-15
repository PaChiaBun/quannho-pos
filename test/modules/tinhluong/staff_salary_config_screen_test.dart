import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quannho_pos/core/providers/permission_provider.dart';
import 'package:quannho_pos/core/providers/session_provider.dart';
import 'package:quannho_pos/core/services/staff_service.dart';
import 'package:quannho_pos/core/services/user_auth_service.dart';
import 'package:quannho_pos/modules/tinhluong/repository/staff_salary_config_repository.dart';
import 'package:quannho_pos/modules/tinhluong/screens/staff_salary_config_screen.dart';

bool _hasInputFocus() {
  final focus = FocusManager.instance.primaryFocus;
  return focus != null && focus is! FocusScopeNode;
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  Future<void> pumpSalaryConfig(
    WidgetTester tester, {
    required Size size,
    required TargetPlatform platform,
    FakeViewPadding viewPadding = FakeViewPadding.zero,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewPadding = viewPadding;
    tester.view.padding = viewPadding;
    tester.view.viewInsets = FakeViewPadding.zero;

    StaffService.rpcTransportOverride = (fn, params) async {
      if (fn == 'get_store_staff_directory_v4') {
        return [
          {
            'user_id': 'u-owner',
            'name': 'Anh Chủ Quán',
            'phone': '0900000000',
            'role': 'owner',
            'is_owner': true,
          },
          {
            'user_id': 'u-cashier-1',
            'name': 'Nguyễn Thu Ngân',
            'phone': '0901111111',
            'role': 'cashier',
            'is_owner': false,
          },
          {
            'user_id': 'u-waiter-1',
            'name': 'Trần Phục Vụ',
            'phone': '0902222222',
            'role': 'waiter',
            'is_owner': false,
          },
          {
            'user_id': 'u-kitchen-1',
            'name': 'Lê Đầu Bếp',
            'phone': '0903333333',
            'role': 'kitchen',
            'is_owner': false,
          },
        ];
      }
      return [];
    };

    final container = ProviderContainer(
      overrides: [
        userActionPermsProvider.overrideWith(
          (ref) async => {'tinhluong.manage_config', 'tinhluong.view_all'},
        ),
        staffSalaryConfigsProvider.overrideWith(
          (ref) async => const [
            StaffSalaryConfig(
              id: 'cfg-1',
              storeId: 'store-1',
              userId: 'u-cashier-1',
              staffName: 'Nguyễn Thu Ngân',
              role: 'cashier',
              salaryMode: 'M1',
              baseSalary: 0,
              hourlyRate: 25000,
              dailyRate: 0,
              expectedDays: 26,
              deductionPerLate: 50000,
              otThresholdHours: 8,
              otMultiplier: 1.5,
            ),
          ],
        ),
      ],
    );
    addTearDown(() {
      container.dispose();
      StaffService.rpcTransportOverride = null;
      tester.view.reset();
      debugDefaultTargetPlatformOverride = null;
    });

    container
        .read(sessionProvider.notifier)
        .setSession(
          const SessionData(
            userId: 'u-owner',
            phone: '0900000000',
            displayName: 'Anh Chủ Quán',
            storeId: 'store-1',
            storeName: 'Quán Demo',
            storeCode: 'DEMO',
            role: 'owner',
            isOwner: true,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(platform: platform),
          home: const StaffSalaryConfigScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Mobile iOS (390x844, notch=59, kb=336)', () {
    testWidgets(
      'Main list excludes owner from required progress, shows real salary rates, sorts unconfigured first, and has Report shortcut',
      (tester) async {
        await pumpSalaryConfig(
          tester,
          size: const Size(390, 844),
          platform: TargetPlatform.iOS,
          viewPadding: const FakeViewPadding(top: 59, bottom: 34),
        );

        // 1/3 non-owner staff configured (excludes owner!)
        expect(find.text('1/3'), findsOneWidget);
        expect(find.text('Còn 2 nhân viên chưa cài lương'), findsOneWidget);
        expect(find.byTooltip('Báo cáo lương'), findsOneWidget);

        // Unconfigured roles (Bếp, Phục vụ) appear BEFORE configured role (Thu ngân)
        final bepY = tester.getTopLeft(find.text('Bếp')).dy;
        await tester.dragUntilVisible(
          find.text('Thu ngân'),
          find.byType(ListView).first,
          const Offset(0, -180),
        );
        await tester.pumpAndSettle();
        // Configured card displays actual salary rate & rules right on the card!
        expect(find.text('25.000 đ/giờ'), findsOneWidget);
        expect(find.text('OT >8h · ×1.5'), findsOneWidget);
        expect(find.text('Trễ −50k'), findsOneWidget);
        expect(bepY, lessThan(400));

        // Owner is tucked into the optional collapsible section at bottom
        await tester.dragUntilVisible(
          find.byKey(const ValueKey('owner_optional_salary_section')),
          find.byType(ListView).first,
          const Offset(0, -250),
        );
        await tester.pumpAndSettle();
        expect(find.text('Chủ quán (không bắt buộc)'), findsOneWidget);

        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      '_PolicyEditor: unified UX, quick chips, ! info hints, live preview, M3 accurate label, auto-all scope when fully configured, keyboard safety',
      (tester) async {
        const kbHeight = 336.0;
        const kbTop = 844.0 - kbHeight;

        await pumpSalaryConfig(
          tester,
          size: const Size(390, 844),
          platform: TargetPlatform.iOS,
          viewPadding: const FakeViewPadding(top: 59, bottom: 34),
        );

        // Open unconfigured role (Bếp)
        final policyBtn = find
            .widgetWithText(FilledButton, 'Thiết lập chính sách')
            .first;
        expect(policyBtn.hitTestable(), findsOneWidget);
        await tester.tap(policyBtn);
        await tester.pumpAndSettle();

        // Clears iOS notch
        expect(
          tester.getRect(find.textContaining('Chính sách ·')).top,
          greaterThanOrEqualTo(59.0),
        );
        expect(
          tester.getRect(find.byTooltip('Đóng')).top,
          greaterThanOrEqualTo(59.0),
        );

        // No raw M1..M5 codes on mode chips; friendly labels shown
        expect(find.widgetWithText(ChoiceChip, 'Theo giờ'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Lương tháng'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Tháng + OT'), findsOneWidget);
        expect(find.textContaining('M1 ·'), findsNothing);

        // Live preview reflects 25.000 đ/giờ default: 8h regular + 1h OT (x1.5) = 237.500 đ
        expect(
          find.byKey(const ValueKey('salary_live_preview_card')),
          findsOneWidget,
        );
        expect(find.text('237.500 đ'), findsOneWidget);

        // Tap quick preset chip "30k" -> updates field & live preview (8*30k + 45k = 285.000 đ)
        await tester.ensureVisible(find.text('30k'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('30k'));
        await tester.pumpAndSettle();
        expect(find.text('= 30.000 đ'), findsOneWidget);
        expect(find.text('285.000 đ'), findsOneWidget);

        // Tap ! info hint button next to "Đơn giá giờ thường" -> opens guidance modal
        final hourlyInfoBtn = find.byTooltip('Giải thích: Đơn giá giờ thường');
        await tester.ensureVisible(hourlyInfoBtn);
        await tester.pumpAndSettle();
        await tester.tap(hourlyInfoBtn);
        await tester.pumpAndSettle();
        expect(find.text('Cái này là gì?'), findsOneWidget);
        expect(find.text('Gợi ý nên chỉnh'), findsOneWidget);
        await tester.tap(find.text('Đã hiểu'));
        await tester.pumpAndSettle();
        expect(find.text('Cái này là gì?'), findsNothing);

        // Switch to "Tháng + OT" (M3) -> verifies accurate OT hourly label (not "Đơn giá giờ thường"!)
        final m3Chip = find.widgetWithText(ChoiceChip, 'Tháng + OT');
        await tester.ensureVisible(m3Chip);
        await tester.pumpAndSettle();
        await tester.tap(m3Chip);
        await tester.pumpAndSettle();
        expect(find.text('Đơn giá 1 giờ OT (đ/giờ)'), findsOneWidget);

        // Switch back to "Theo giờ" and test keyboard bar + dismiss + collapsible OT/Late
        final m1Chip = find.widgetWithText(ChoiceChip, 'Theo giờ');
        await tester.ensureVisible(m1Chip);
        await tester.pumpAndSettle();
        await tester.tap(m1Chip);
        await tester.pumpAndSettle();

        final hourlyField = find.byType(TextField).last;
        await tester.ensureVisible(hourlyField);
        await tester.pumpAndSettle();
        await tester.tap(hourlyField);
        await tester.pump();
        expect(_hasInputFocus(), isTrue);

        tester.view.viewInsets = const FakeViewPadding(bottom: kbHeight);
        await tester.pumpAndSettle();

        final doneBtn = find.byKey(const ValueKey('salary_keyboard_done_btn'));
        final saveBtn = find.text('Áp dụng cho người chưa cấu hình');
        expect(doneBtn, findsOneWidget);
        expect(tester.getRect(doneBtn).bottom, lessThanOrEqualTo(kbTop));
        expect(tester.getRect(saveBtn).bottom, lessThanOrEqualTo(kbTop));

        // 1) Dismiss via Xong button
        await tester.tap(doneBtn);
        await tester.pumpAndSettle();
        expect(_hasInputFocus(), isFalse);

        // 2) Tap header dismisses keyboard
        await tester.tap(hourlyField);
        await tester.pump();
        expect(_hasInputFocus(), isTrue);
        await tester.tap(find.textContaining('Chính sách ·'));
        await tester.pumpAndSettle();
        expect(_hasInputFocus(), isFalse);

        // 3) Expand OT section -> type Vietnamese decimal comma "1,5" -> normalized to "1.5"
        final otSection = find.byKey(const ValueKey('section_ot_collapsible'));
        await tester.ensureVisible(otSection);
        await tester.pumpAndSettle();
        await tester.tap(otSection);
        await tester.pumpAndSettle();

        final otMulField = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == '1.5',
        );
        await tester.ensureVisible(otMulField);
        await tester.pumpAndSettle();
        await tester.enterText(otMulField, '1,5');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(otMulField).controller!.text, '1.5');
        await tester.enterText(otMulField, '1.5.2');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(otMulField).controller!.text, '1.52');

        // 4) Clear button empties field -> tapping Save while kb open shows inline error above modal
        await tester.tap(find.byTooltip('Xoá số'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(otMulField).controller!.text, '');
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(_hasInputFocus(), isFalse);
        expect(
          find.textContaining('Hệ số OT phải từ 1 đến 10').hitTestable(),
          findsOneWidget,
        );

        // 5) Expand Late Penalty section & flip Switch OFF -> shows "Không trừ"
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        final lateSection = find.byKey(
          const ValueKey('section_late_collapsible'),
        );
        await tester.ensureVisible(lateSection);
        await tester.pumpAndSettle();
        await tester.tap(lateSection);
        await tester.pumpAndSettle();
        final lateSwitch = find.byType(Switch);
        await tester.ensureVisible(lateSwitch);
        await tester.pumpAndSettle();
        await tester.tap(lateSwitch);
        await tester.pumpAndSettle();
        expect(find.text('Không trừ'), findsOneWidget);

        // Close editor & open fully-configured role ("Thu ngân") -> auto-selects all scope!
        await tester.tap(find.byTooltip('Đóng'));
        await tester.pumpAndSettle();

        await tester.dragUntilVisible(
          find.text('Thu ngân'),
          find.byType(ListView).first,
          const Offset(0, -180),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(OutlinedButton, 'Thiết lập chính sách').first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Cập nhật cho cả nhóm (1)'), findsOneWidget);

        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      '_EditSheet (Theo nhân viên): displays salary rate on list card, shares unified form, has X button & Xong bar, inline error',
      (tester) async {
        const kbHeight = 336.0;
        const kbTop = 844.0 - kbHeight;

        await pumpSalaryConfig(
          tester,
          size: const Size(390, 844),
          platform: TargetPlatform.iOS,
          viewPadding: const FakeViewPadding(top: 59, bottom: 34),
        );

        await tester.tap(find.text('Theo nhân viên'));
        await tester.pumpAndSettle();

        // Configured employee card shows real rate on list
        await tester.dragUntilVisible(
          find.text('Nguyễn Thu Ngân'),
          find.byType(ListView).first,
          const Offset(0, -150),
        );
        await tester.pumpAndSettle();
        expect(find.text('Theo giờ · 25.000 đ/giờ'), findsOneWidget);

        await tester.tap(find.text('Nguyễn Thu Ngân'));
        await tester.pumpAndSettle();

        // Unified shell + unified form (same mode pills + live preview + X button!)
        expect(find.byTooltip('Đóng'), findsOneWidget);
        expect(find.text('Thiết lập riêng'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('salary_live_preview_card')),
          findsOneWidget,
        );
        expect(
          tester.getRect(find.text('Chỉnh cấu hình lương')).top,
          greaterThanOrEqualTo(59.0),
        );

        final hourlyField = find.byType(TextField).last;
        await tester.ensureVisible(hourlyField);
        await tester.pumpAndSettle();
        await tester.tap(hourlyField);
        await tester.pump();
        tester.view.viewInsets = const FakeViewPadding(bottom: kbHeight);
        await tester.pumpAndSettle();

        final doneBtn = find.byKey(const ValueKey('salary_keyboard_done_btn'));
        final saveBtn = find.text('Lưu cấu hình');
        expect(doneBtn, findsOneWidget);
        expect(tester.getRect(doneBtn).bottom, lessThanOrEqualTo(kbTop));
        expect(tester.getRect(saveBtn).bottom, lessThanOrEqualTo(kbTop));

        await tester.tap(doneBtn);
        await tester.pumpAndSettle();
        expect(_hasInputFocus(), isFalse);

        // Invalid hourly=0 shows inline error visible above modal
        await tester.enterText(hourlyField, '0');
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(
          find.text('Vui lòng nhập đơn giá giờ hợp lệ (> 0).').hitTestable(),
          findsOneWidget,
        );

        debugDefaultTargetPlatformOverride = null;
      },
    );
  });

  group('Mobile Android (390x844, topSafe=24, kb=310)', () {
    testWidgets('_PolicyEditor clears status bar & keyboard cleanly', (
      tester,
    ) async {
      const kbHeight = 310.0;
      const kbTop = 844.0 - kbHeight;

      await pumpSalaryConfig(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.android,
        viewPadding: const FakeViewPadding(top: 24, bottom: 48),
      );

      await tester.tap(
        find.widgetWithText(FilledButton, 'Thiết lập chính sách').first,
      );
      await tester.pumpAndSettle();

      expect(
        tester.getRect(find.textContaining('Chính sách ·')).top,
        greaterThanOrEqualTo(24.0),
      );

      final hourlyField = find.byType(TextField).first;
      await tester.ensureVisible(hourlyField);
      await tester.pumpAndSettle();
      await tester.tap(hourlyField);
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: kbHeight);
      await tester.pumpAndSettle();

      final saveBtn = find.text('Áp dụng cho người chưa cấu hình');
      expect(tester.getRect(saveBtn).bottom, lessThanOrEqualTo(kbTop));
      await tester.tap(find.byKey(const ValueKey('salary_keyboard_done_btn')));
      await tester.pumpAndSettle();
      expect(_hasInputFocus(), isFalse);

      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('Tablet & PC (650x900, iPad Landscape 1024x768, Desktop 1280x800)', () {
    testWidgets('Small Tablet 650x900: zero overflow & card button tappable', (
      tester,
    ) async {
      await pumpSalaryConfig(
        tester,
        size: const Size(650, 900),
        platform: TargetPlatform.android,
        viewPadding: const FakeViewPadding(top: 24, bottom: 20),
      );

      final policyBtn = find
          .widgetWithText(FilledButton, 'Thiết lập chính sách')
          .first;
      expect(policyBtn.hitTestable(), findsOneWidget);
      await tester.tap(policyBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('Chính sách ·'), findsOneWidget);

      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
      'iPad Landscape 1024x768: zero overflow, kb safe, barrier unfocuses first, _EditSheet fills full height',
      (tester) async {
        const kbHeight = 350.0;
        const kbTop = 768.0 - kbHeight;

        await pumpSalaryConfig(
          tester,
          size: const Size(1024, 768),
          platform: TargetPlatform.iOS,
          viewPadding: const FakeViewPadding(top: 24, bottom: 20),
        );

        final policyBtn = find
            .widgetWithText(FilledButton, 'Thiết lập chính sách')
            .first;
        expect(policyBtn.hitTestable(), findsOneWidget);
        await tester.tap(policyBtn);
        await tester.pumpAndSettle();

        final hourlyField = find.byType(TextField).last;
        await tester.ensureVisible(hourlyField);
        await tester.pumpAndSettle();
        await tester.tap(hourlyField);
        await tester.pump();
        tester.view.viewInsets = const FakeViewPadding(bottom: kbHeight);
        await tester.pumpAndSettle();

        expect(
          tester.getRect(find.text('Áp dụng cho người chưa cấu hình')).bottom,
          lessThanOrEqualTo(kbTop),
        );

        // First barrier tap only dismisses keyboard without closing dialog
        await tester.tapAt(const Offset(50, 200));
        await tester.pumpAndSettle();
        expect(_hasInputFocus(), isFalse);
        expect(find.textContaining('Chính sách ·'), findsOneWidget);

        // Second barrier tap when kb closed dismisses dialog
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(50, 200));
        await tester.pumpAndSettle();
        expect(find.textContaining('Chính sách ·'), findsNothing);

        // _EditSheet fills full drawer height on iPad
        await tester.tap(find.text('Theo nhân viên'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nguyễn Thu Ngân'));
        await tester.pumpAndSettle();

        final drawerMaterial = tester.getRect(
          find
              .ancestor(
                of: find.text('Chỉnh cấu hình lương'),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(drawerMaterial.top, 0.0);
        expect(drawerMaterial.bottom, 768.0);
        expect(find.byTooltip('Đóng'), findsOneWidget);

        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'PC Desktop 1280x800: full-height drawer, no virtual kb bar, ! hint opens Dialog cleanly',
      (tester) async {
        await pumpSalaryConfig(
          tester,
          size: const Size(1280, 800),
          platform: TargetPlatform.macOS,
        );

        await tester.tap(
          find.widgetWithText(FilledButton, 'Thiết lập chính sách').first,
        );
        await tester.pumpAndSettle();

        final hourlyField = find.byType(TextField).last;
        await tester.ensureVisible(hourlyField);
        await tester.pumpAndSettle();
        await tester.tap(hourlyField);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('salary_keyboard_done_btn')),
          findsNothing,
        );

        // On Desktop (>=600px), ! info button opens Dialog
        await tester.tap(find.byTooltip('Giải thích: Đơn giá giờ thường'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.text('Cái này là gì?'), findsOneWidget);
        await tester.tap(find.text('Đã hiểu'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);

        await tester.tap(find.byTooltip('Đóng'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Theo nhân viên'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nguyễn Thu Ngân'));
        await tester.pumpAndSettle();

        final editDrawerRect = tester.getRect(
          find
              .ancestor(
                of: find.text('Chỉnh cấu hình lương'),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(editDrawerRect.top, 0.0);
        expect(editDrawerRect.bottom, 800.0);
        expect(find.byTooltip('Đóng'), findsOneWidget);

        debugDefaultTargetPlatformOverride = null;
      },
    );
  });
}
