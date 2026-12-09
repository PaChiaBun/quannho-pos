import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quannho_pos/features/ai_assistant/classifier/intent_classifier.dart';
import 'package:quannho_pos/features/ai_assistant/providers/boom_chat_provider.dart';
import 'package:quannho_pos/features/ai_assistant/services/boom_read_only_data_service.dart';
import 'package:quannho_pos/modules/finance/providers/finance_providers.dart';
import 'package:quannho_pos/modules/finance/repository/finance_repository.dart';
import 'package:quannho_pos/modules/finance/screens/add_transaction_sheet.dart';
import 'package:quannho_pos/modules/ops/repository/ops_repository.dart';

class _FakeFinance extends FinanceRepository {
  final created = <String>[];
  @override
  Future<String> createCategory({
    required String name,
    required String type,
    String? icon,
    String? color,
  }) async {
    created.add('$type:$name');
    return 'moi';
  }
}

Future<_FakeFinance> _pumpSheet(WidgetTester tester) async {
  final fake = _FakeFinance();
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      financeRepositoryProvider.overrideWithValue(fake),
      expenseCategoriesProvider.overrideWith((ref) async => const [
        FinanceCategoryModel(id: 'dien', name: 'Tiền điện', type: 'expense', isSystem: true),
      ]),
    ],
    child: const MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: AddTransactionSheet(initialType: 'expense'))),
    ),
  ));
  await tester.pumpAndSettle();
  return fake;
}

Future<void> _typeCategory(WidgetTester tester, String name) async {
  await tester.tap(find.byType(ActionChip));
  await tester.pumpAndSettle();
  await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), name);
  await tester.tap(find.widgetWithText(FilledButton, 'Thêm'));
  await tester.pumpAndSettle();
}

OpsDailyLogModel log(String status, String date) => OpsDailyLogModel.fromMap({
  'id': 'l',
  'store_id': 's',
  'template_id': 't',
  'log_date': date,
  'status': status,
});

void main() {
  group('Vận hành: Bỏ sót (đối chiếu llms.txt 28/10)', () {
    test('Việc ngày đã qua chưa làm → Bỏ sót, không còn ở Chờ', () {
      final l = log('pending', '2000-01-01');
      expect(l.isMissed, isTrue);
      expect(l.isPending, isFalse);
    });

    test('Việc hôm nay / sắp tới chưa làm vẫn là Chờ', () {
      final l = log('pending', '2999-01-01');
      expect(l.isMissed, isFalse);
      expect(l.isPending, isTrue);
    });

    test('Đã làm ngày cũ vẫn là Đã làm; missed lưu sẵn vẫn là Bỏ sót', () {
      expect(log('completed', '2000-01-01').isMissed, isFalse);
      expect(log('missed', '2999-01-01').isMissed, isTrue);
    });

    test('Báo cáo đếm việc cũ chưa làm vào Bỏ sót', () {
      final r = OpsStaffReport(
        staffId: 'a',
        staffName: 'A',
        logs: [log('pending', '2000-01-01'), log('completed', '2000-01-01')],
      );
      expect(r.missed, 1);
      expect(r.pending, 0);
    });
  });

  group('Thu Chi: tạo danh mục riêng', () {
    testWidgets('Bấm Thêm, nhập tên → tạo danh mục chi mới', (tester) async {
      final fake = await _pumpSheet(tester);
      await _typeCategory(tester, '  Gas  ');
      expect(fake.created, ['expense:Gas']);
    });

    testWidgets('Trùng tên có sẵn (khác hoa thường) → không tạo thêm', (tester) async {
      final fake = await _pumpSheet(tester);
      await _typeCategory(tester, 'tiền điện');
      expect(fake.created, isEmpty);
    });
  });

  group('Boom: dự báo mua hàng đọc số kho', () {
    test('Câu dự báo mua hàng đi đường số liệu, không rơi sang hướng dẫn', () {
      final c = IntentClassifier.classify('dự báo mua hàng tuần này');
      expect(c.intent, 'purchase_forecast');
      expect(kBoomDataIntents, contains('purchase_forecast'));
    });

    String q(num n) => n % 1 == 0 ? n.toInt().toString() : n.toStringAsFixed(1);
    const alerts = [
      BoomStockAlert(name: 'Sữa', stockQuantity: 2, minimumStock: 10),
      BoomStockAlert(name: 'Đường', stockQuantity: 5, minimumStock: 5),
    ];

    test('Dự báo nêu lượng cần nhập = tối thiểu − tồn', () {
      final r = boomStockReply(alerts, forecast: true, qty: q);
      expect(r, contains('Sữa: còn 2, tối thiểu 10 → nhập thêm ít nhất 8'));
      expect(r, contains('Đường: còn 5, tối thiểu 5 → đang chạm mức tối thiểu'));
      expect(r, contains('chưa tính lượng bán sắp tới'));
    });

    test('Câu "kho sắp hết" giữ nguyên lời cũ', () {
      final r = boomStockReply(alerts, forecast: false, qty: q);
      expect(r, startsWith('Có 2 mặt hàng cần chú ý: Sữa: còn 2, tối thiểu 10; Đường'));
      expect(r, isNot(contains('nhập thêm ít nhất')));
    });
  });

  test('Chi lương: phiếu chi do máy chủ ghi, app không tự ghi phiếu tự động', () {
    final repo = File('lib/modules/tinhluong/repository/tinhluong_repository.dart').readAsStringSync();
    expect(repo, isNot(contains('recordPayrollExpense')));
    expect(repo, isNot(contains("from('finance_records').insert")));
    final sql = File('supabase/migrations/20261106_chi_luong_vao_thu_chi_v1.sql').readAsStringSync();
    expect(sql, contains("WHEN (NEW.status = 'paid' AND OLD.status IS DISTINCT FROM 'paid')"));
  });
}
