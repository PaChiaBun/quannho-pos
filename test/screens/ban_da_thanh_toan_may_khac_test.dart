// A Đảnh 01/12, 04/12: in tạm tính ở máy này, thu tiền ở máy kia, rồi bấm Thanh toán lại ở máy này →
// máy chủ trả SESSION_ALREADY_SETTLED, app báo "Thanh toán thất bại, báo chủ app" và giữ bảng (bấm lại 3 lần).
// Chấm công / đổi quán: văng app vì dùng setState/ref sau khi màn đã đóng (LILY TP, Nhai Nhai PVC 30/11).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String between(String src, String from, String to) {
    final a = src.indexOf(from);
    expect(a, isNot(-1), reason: 'không thấy $from');
    return src.substring(a, src.indexOf(to, a));
  }

  test('bàn đã thu ở máy khác: báo nhẹ, đóng bảng, không rơi vào "Thanh toán thất bại"', () {
    final ban = File('lib/screens/ban_screen.dart').readAsStringSync();
    final checkout = between(ban, 'Future<void> _checkout(', 'final message = QrErrorCode.toUserMessage(');
    final nhanh = between(checkout, 'if (errorCode == QrErrorCode.sessionAlreadySettled)', 'if (errorCode == QrErrorCode.financialQuoteChanged)');
    expect(nhanh, contains('đã được thanh toán rồi'));
    expect(nhanh, contains('ref.invalidate(activeSessionsProvider)'));
    expect(nhanh, contains('Navigator.of(context).pop()'));
    expect(nhanh, contains('return;'));
    expect(nhanh, isNot(contains('throw')));
  });

  test('chấm công: cập nhật giao diện sau lệnh chờ chỉ khi màn còn mở', () {
    final cc = File('lib/screens/chamcong_screen.dart').readAsStringSync();
    final h = between(cc, 'Future<void> _handleClockAction(', '\n  }\n');
    expect(RegExp(r'finally \{\s*setState').hasMatch(h), isFalse);
  });

  test('đổi quán: giữ kho provider từ đầu, không dùng ref sau khi nhập mật khẩu', () {
    final st = File('lib/screens/settings_screen.dart').readAsStringSync();
    final p = between(st, 'void _showStorePicker(', 'UserAuthService.getUserStores(');
    expect(p, contains('ProviderScope.containerOf(context, listen: false)'));
    expect(st, contains('container.read(sessionProvider.notifier).updateStore(st)'));
    expect(st, isNot(contains('ref.read(sessionProvider.notifier).updateStore(st)')));
  });
}
