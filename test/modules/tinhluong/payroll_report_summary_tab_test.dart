import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quannho_pos/core/providers/app_providers.dart';
import 'package:quannho_pos/core/providers/permission_provider.dart';
import 'package:quannho_pos/core/repositories/module_repository.dart';
import 'package:quannho_pos/modules/tinhluong/providers/tinhluong_providers.dart';
import 'package:quannho_pos/modules/tinhluong/repository/staff_salary_config_repository.dart';
import 'package:quannho_pos/modules/tinhluong/repository/tinhluong_repository.dart';
import 'package:quannho_pos/modules/tinhluong/screens/payroll_report_summary_tab.dart';
import 'package:quannho_pos/modules/tinhluong/screens/staff_salary_config_screen.dart';

ModuleConfig _mod(String id, bool active) => ModuleConfig(
  id: id,
  label: id,
  icon: 'payments',
  position: 0,
  isActive: active,
);

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('PayrollReportSummaryTab: shows disabled state when tinhluong module is OFF', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeModulesProvider.overrideWithValue(
            AsyncData([_mod('tinhluong', false)]),
          ),
          userActionPermsProvider.overrideWith(
            (ref) async => {'tinhluong.view_all', 'tinhluong.manage_config'},
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: PayrollReportSummaryTab()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Module Tính Lương đang tắt'), findsOneWidget);
  });

  testWidgets('PayrollReportSummaryTab: fail-closed when missing tinhluong.view_all', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeModulesProvider.overrideWithValue(
            AsyncData([_mod('tinhluong', true)]),
          ),
          userActionPermsProvider.overrideWith((ref) async => <String>{}),
        ],
        child: const MaterialApp(
          home: Scaffold(body: PayrollReportSummaryTab()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bạn không có quyền xem báo cáo lương'), findsOneWidget);
  });

  testWidgets(
    'PayrollReportSummaryTab & ShortcutBanner: render payroll summary, periods, and action buttons respecting permissions',
    (tester) async {
      const samplePeriods = [
        PayrollPeriodModel(
          id: 'p-1',
          storeId: 's-1',
          name: 'Tháng 12/2026',
          periodType: 'monthly',
          fromDate: '2026-12-01',
          toDate: '2026-12-31',
          status: 'draft',
          totalAmount: 14500000,
          createdAt: '2026-12-01T00:00:00Z',
        ),
      ];
      const sampleConfigs = [
        StaffSalaryConfig(
          id: 'c-1',
          storeId: 's-1',
          userId: 'u-1',
          staffName: 'Lan',
          role: 'cashier',
          salaryMode: 'M1',
          baseSalary: 0,
          hourlyRate: 25000,
          dailyRate: 0,
          expectedDays: 26,
          deductionPerLate: 50000,
          otThresholdHours: 8,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeModulesProvider.overrideWithValue(
              AsyncData([_mod('tinhluong', true)]),
            ),
            userActionPermsProvider.overrideWith(
              (ref) async => {'tinhluong.view_all', 'tinhluong.manage_config'},
            ),
            payrollPeriodsProvider.overrideWith((ref) async => samplePeriods),
            staffSalaryConfigsProvider.overrideWith(
              (ref) async => sampleConfigs,
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PayrollReportSummaryTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('BÁO CÁO QUỸ LƯƠNG'), findsOneWidget);
      expect(find.text('Kỳ gần nhất: Tháng 12/2026'), findsOneWidget);
      expect(find.text('1 NV đã cài lương'), findsOneWidget);
      expect(find.text('Báo cáo lương chi tiết'), findsOneWidget);
      expect(find.text('Cấu hình lương'), findsOneWidget);
      expect(find.text('Sổ Tính Lương'), findsOneWidget);
      expect(find.text('Tháng 12/2026'), findsOneWidget);
    },
  );

  testWidgets(
    'PayrollReportShortcutBanner: hides Config button when missing tinhluong.manage_config',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeModulesProvider.overrideWithValue(
              AsyncData([_mod('tinhluong', true)]),
            ),
            userActionPermsProvider.overrideWith(
              (ref) async => {'tinhluong.view_all'},
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PayrollReportShortcutBanner()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Liên kết Tính Lương'), findsOneWidget);
      expect(find.text('Báo cáo lương'), findsOneWidget);
      expect(find.text('Cấu hình'), findsNothing);
    },
  );
}
