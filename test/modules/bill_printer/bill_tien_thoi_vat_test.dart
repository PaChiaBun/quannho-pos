import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:quannho_pos/modules/bill_printer/models/bill_block.dart';
import 'package:quannho_pos/modules/bill_printer/models/bill_block_template.dart';
import 'package:quannho_pos/modules/bill_printer/screens/bill_preview_screen.dart';
import 'package:quannho_pos/modules/bill_printer/widgets/bill_preview_widget.dart';

class _TestFontLoader implements PdfFontLoader {
  @override
  Future<pw.Font> loadRegular() async => pw.Font.helvetica();
  @override
  Future<pw.Font> loadBold() async => pw.Font.helveticaBold();
}

void main() {
  group('BillData tiền khách đưa & tiền thối', () {
    BillData makeBill({
      required double total,
      double daTruVi = 0,
      double cashReceived = 0,
    }) =>
        BillData(
          shopName: 'Quán Nhỏ',
          orderNumber: 'ORD-001',
          createdAt: DateTime(2026, 12, 9, 11, 30),
          items: const [BillItem(name: 'Cà phê sữa', qty: 2, price: 35000)],
          subtotal: total,
          total: total,
          daTruVi: daTruVi,
          cashReceived: cashReceived,
          paymentMethod: 'cash',
        );

    test('tính tiền thối đúng khi khách đưa lớn hơn tổng', () {
      final b = makeBill(total: 70000, cashReceived: 100000);
      expect(b.hasValidCashReceived, isTrue);
      expect(b.changeAmount, 30000);
      expect(b.total, 70000); // không đổi tổng đơn
    });

    test('tính tiền thối theo số còn phải trả khi đã trừ cọc ví', () {
      final b = makeBill(total: 120000, daTruVi: 50000, cashReceived: 100000);
      expect(b.conPhaiTra, 70000);
      expect(b.hasValidCashReceived, isTrue);
      expect(b.changeAmount, 30000);
    });

    test('khách đưa đúng tiền -> hợp lệ, tiền thối = 0', () {
      final b = makeBill(total: 70000, cashReceived: 70000);
      expect(b.hasValidCashReceived, isTrue);
      expect(b.changeAmount, 0);
    });

    test('không nhập hoặc nhập nhỏ hơn số phải trả -> không in tiền thối âm', () {
      expect(makeBill(total: 70000, cashReceived: 0).hasValidCashReceived, isFalse);
      expect(makeBill(total: 70000, cashReceived: 50000).hasValidCashReceived, isFalse);
      expect(makeBill(total: 70000, cashReceived: 50000).changeAmount, 0);
    });
  });

  group('BillData thuế VAT trên bill', () {
    test('parseTaxRate đọc được cả chuỗi và số, chặn biên 0..100', () {
      expect(BillData.parseTaxRate('8'), 8.0);
      expect(BillData.parseTaxRate(10), 10.0);
      expect(BillData.parseTaxRate(null), 8.0);
      expect(BillData.parseTaxRate('abc', fallback: 5.0), 5.0);
      expect(BillData.parseTaxRate(-5), 0.0);
      expect(BillData.parseTaxRate(150), 100.0);
    });

    test('tắt showTax -> không hiện dòng VAT', () {
      expect(
        BillData.resolveVatDisplay(tax: 8000, total: 108000, showTax: false, taxRatePercent: 8),
        isNull,
      );
    });

    test('bật showTax, không có tax riêng -> tính VAT đã gồm trong giá bán', () {
      final v = BillData.resolveVatDisplay(
        tax: 0,
        total: 108000,
        showTax: true,
        taxRatePercent: 8,
      );
      expect(v, isNotNull);
      expect(v!.isIncluded, isTrue);
      expect(v.label, 'Đã gồm VAT (8%):');
      expect(v.amount, closeTo(8000, 0.01));
    });

    test('bật showTax, có bill.tax > 0 -> dùng trực tiếp bill.tax', () {
      final v = BillData.resolveVatDisplay(
        tax: 10000,
        total: 110000,
        showTax: true,
        taxRatePercent: 8,
      );
      expect(v, isNotNull);
      expect(v!.isIncluded, isFalse);
      expect(v.label, 'Thuế VAT:');
      expect(v.amount, 10000);
    });
  });

  group('Render PDF & Preview khi bật tiền thối và VAT', () {
    test('BillPdfGenerator.generateReceipt dựng PDF thành công với tiền thối + VAT', () async {
      final prevLoader = BillPdfGenerator.fontLoader;
      BillPdfGenerator.fontLoader = _TestFontLoader();
      try {
        final tpl = BillBlockTemplate.defaultTemplate();
        final blocks = tpl.blocks.map((b) {
          if (b.type == BillBlockType.totals) {
            return b.copyWith(config: {
              ...b.config,
              'showTax': true,
              'taxRate': '8',
              'showChange': true,
            });
          }
          return b;
        }).toList();
        final customTpl = tpl.copyWith(blocks: blocks);

        final bill = BillData(
          shopName: 'Quán Nhỏ',
          orderNumber: 'ORD-009',
          createdAt: DateTime(2026, 12, 9, 11, 40),
          items: const [BillItem(name: 'Trà đào', qty: 2, price: 54000)],
          subtotal: 108000,
          total: 108000,
          cashReceived: 200000,
          paymentMethod: 'cash',
        );

        final bytes = await BillPdfGenerator.generateReceipt(
          bill,
          templateOverride: customTpl,
        );
        expect(bytes, isNotEmpty);
      } finally {
        BillPdfGenerator.fontLoader = prevLoader;
      }
    });

    testWidgets('BillPreviewWidget hiện dòng VAT và Khách đưa / Tiền thối theo cấu hình', (tester) async {
      final base = BillBlockTemplate.defaultTemplate();
      final blocks = base.blocks.map((b) {
        if (b.type == BillBlockType.totals) {
          return b.copyWith(config: {
            ...b.config,
            'showTax': true,
            'taxRate': '10',
            'showChange': true,
          });
        }
        return b;
      }).toList();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BillPreviewWidget(tpl: base.copyWith(blocks: blocks)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Đã gồm VAT (10%):'), findsOneWidget);
      expect(find.text('Khách đưa:'), findsOneWidget);
      expect(find.text('Tiền thối:'), findsOneWidget);
    });
  });
}
