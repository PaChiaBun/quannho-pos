import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quannho_pos/core/repositories/ban_repository.dart';
import 'package:quannho_pos/core/repositories/kitchen_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('mergeSavedPendingItems', () {
    BanSessionItemModel makeItem(String id, {String status = 'chua_gui'}) =>
        BanSessionItemModel(
          id: id,
          sessionId: 'sess-1',
          productId: 'prod-1',
          productName: 'Cà phê sữa',
          price: 29000,
          quantity: 1,
          addedAt: 1700000000000,
          kitchenStatus: status,
        );

    test('trả nguyên danh sách cũ khi không có lô lưu nền', () {
      final current = [makeItem('a')];
      final merged = mergeSavedPendingItems(current, const []);
      expect(merged.map((e) => e.id).toList(), ['a']);
    });

    test('ghép đúng dòng vừa lưu nền với định dạng addSessionItemsInBackground và chống trùng id', () {
      final current = [makeItem('existing-1', status: 'da_gui')];
      final addedAtIso = DateTime.utc(2026, 12, 9, 5, 30, 0).toIso8601String();
      final batch = PendingItemAdd(
        sessionId: 'sess-1',
        rows: [
          {
            'id': 'existing-1', // trùng -> bỏ qua
            'session_id': 'sess-1',
            'product_id': 'prod-1',
            'product_name': 'Cà phê sữa',
            'unit_price': 29000,
            'quantity': 1,
            'subtotal': 29000.0,
            'note': null,
            'modifiers_json': null,
            'kitchen_status': 'chua_gui',
            'added_at': addedAtIso,
          },
          {
            'id': 'new-1',
            'session_id': 'sess-1',
            'product_id': 'prod-2',
            'product_name': 'Trà đào cam sả',
            'unit_price': 45000,
            'quantity': 2,
            'subtotal': 90000.0,
            'note': 'Ít đường',
            'modifiers_json': '[{"name":"Size L","price":10000}]',
            'kitchen_status': 'chua_gui',
            'added_at': addedAtIso,
            'added_by': 'Thu ngân A',
          },
        ],
      );

      final merged = mergeSavedPendingItems(current, [batch]);
      expect(merged.length, 2);
      expect(merged[0].id, 'existing-1');
      expect(merged[0].kitchenStatus, 'da_gui');
      expect(merged[1].id, 'new-1');
      expect(merged[1].productName, 'Trà đào cam sả');
      expect(merged[1].price, 45000);
      expect(merged[1].quantity, 2);
      expect(merged[1].note, 'Ít đường');
      expect(merged[1].addedBy, 'Thu ngân A');
      expect(merged[1].kitchenStatus, 'chua_gui');
      expect(
        merged[1].addedAt,
        DateTime.utc(2026, 12, 9, 5, 30, 0).millisecondsSinceEpoch,
      );
    });

    test('chống trùng id giữa nhiều lô lưu nền liên tiếp và bỏ qua dòng thiếu id', () {
      final batch1 = PendingItemAdd(
        sessionId: 'sess-1',
        rows: [
          {
            'id': 'dup-id',
            'session_id': 'sess-1',
            'product_id': 'p1',
            'product_name': 'Bánh mì',
            'unit_price': 25000,
            'quantity': 1,
            'subtotal': 25000.0,
            'kitchen_status': 'chua_gui',
            'added_at': DateTime.utc(2026, 12, 9, 6, 0).toIso8601String(),
          },
          {
            'session_id': 'sess-1',
            'product_name': 'Thiếu id',
            'unit_price': 10000,
            'quantity': 1,
            'subtotal': 10000.0,
          },
        ],
      );
      final batch2 = PendingItemAdd(
        sessionId: 'sess-1',
        rows: [
          {
            'id': 'dup-id',
            'session_id': 'sess-1',
            'product_id': 'p1',
            'product_name': 'Bánh mì',
            'unit_price': 25000,
            'quantity': 1,
            'subtotal': 25000.0,
            'kitchen_status': 'chua_gui',
            'added_at': DateTime.utc(2026, 12, 9, 6, 0).toIso8601String(),
          },
        ],
      );

      final merged = mergeSavedPendingItems(const [], [batch1, batch2]);
      expect(merged.map((e) => e.id).toList(), ['dup-id']);
    });
  });

  group('kitchenFallbackPollSeconds', () {
    test('giữ 10s khi Realtime subscribed, hạ xuống 4s khi lỗi/rớt kết nối', () {
      expect(kitchenFallbackPollSeconds(RealtimeSubscribeStatus.subscribed), 10);
      expect(
        kitchenFallbackPollSeconds(RealtimeSubscribeStatus.channelError),
        4,
      );
      expect(kitchenFallbackPollSeconds(RealtimeSubscribeStatus.timedOut), 4);
      expect(kitchenFallbackPollSeconds(RealtimeSubscribeStatus.closed), 4);
    });
  });

  group('Chống crash unmounted & tối ưu gửi bếp (source guard)', () {
    test('dashboard_screen._navigateTo chặn gọi ref.read khi unmounted', () {
      final src = File('lib/screens/dashboard_screen.dart').readAsStringSync();
      expect(src, contains('void _navigateTo(String? route) {\n    if (route == null || !mounted) return;'));
    });

    test('pos_screen: fly animation chặn unmounted & cache bàn Mang đi làm mới khi bận / tự phục hồi khi FK 23503', () {
      final src = File('lib/screens/pos_screen.dart').readAsStringSync();
      expect(src, contains('onComplete: () {\n        if (!mounted) return;\n        setState(() {'));
      expect(src, contains('_takeawayTablesCache'));
      expect(src, contains('if (tableId == null && usedCache)'));
      expect(src, contains("if (e.code == '23503')"));
    });

    test('ban_screen: bật spinner ngay, ghép pending không refetch thừa, báo số dòng món không bị 0 với món lẻ', () {
      final src = File('lib/screens/ban_screen.dart').readAsStringSync();
      final idxStart = src.indexOf('Future<void> _sendToKitchen(');
      final idxImpl = src.indexOf('Future<void> _sendToKitchenImpl(');
      expect(idxStart, isPositive);
      expect(idxImpl, greaterThan(idxStart));
      final sendBody = src.substring(idxStart, idxImpl);
      expect(sendBody, contains('_isSendingToKitchen = true;'));
      expect(sendBody, contains('mergeSavedPendingItems(items, pendingSnapshot)'));
      expect(sendBody, contains('await Future.wait(noteUpdates);'));
      expect(sendBody, isNot(contains('fetchActiveSessionItems(')));
      expect(
        sendBody.indexOf('_isSendingToKitchen = true;'),
        lessThan(sendBody.indexOf('_awaitPendingAdds')),
      );
      expect(src, contains("Đã gửi bếp\${roundNum != null ? ' Đợt \$roundNum' : ''} — \${unsent.length} món"));
    });

    test('kitchen_repository: tự tải bù khi Realtime rớt hoặc nối lại sau rớt', () {
      final src = File('lib/core/repositories/kitchen_repository.dart').readAsStringSync();
      expect(src, contains('var hadRealtimeDrop = false;'));
      expect(src, contains('if (hadRealtimeDrop) {\n                hadRealtimeDrop = false;\n                refreshSoon(storeId);'));
    });
  });
}
