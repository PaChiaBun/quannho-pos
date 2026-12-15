import 'package:flutter_test/flutter_test.dart';
import 'package:quannho_pos/core/services/staff_service.dart';

void main() {
  group('StaffService.parseActionPermissions', () {
    test('nên parse đúng từ mảng List<String> hợp lệ', () {
      final input = ['pos.cancel_bill', 'tinhluong.view_all'];
      final result = StaffService.parseActionPermissions(input);
      expect(result, ['pos.cancel_bill', 'tinhluong.view_all']);
    });

    test('nên parse đúng từ JSON string mảng hợp lệ', () {
      final input = '["pos.cancel_bill", "tinhluong.view_all"]';
      final result = StaffService.parseActionPermissions(input);
      expect(result, ['pos.cancel_bill', 'tinhluong.view_all']);
    });

    test('nên lọc bỏ các action không nằm trong kAllActions', () {
      final input = ['pos.cancel_bill', 'unknown.action', 'tinhluong.manage_config'];
      final result = StaffService.parseActionPermissions(input);
      expect(result, ['pos.cancel_bill', 'tinhluong.manage_config']);
    });

    test('nên fail-closed (trả về rỗng) khi input là null', () {
      final result = StaffService.parseActionPermissions(null);
      expect(result, isEmpty);
    });

    test('nên fail-closed khi override mảng rỗng [] rõ ràng', () {
      final result = StaffService.parseActionPermissions([]);
      expect(result, isEmpty);
    });

    test('nên fail-closed khi chuỗi JSON bị malformed', () {
      final input = '["pos.cancel_bill", '; // Lỗi cú pháp JSON
      final result = StaffService.parseActionPermissions(input);
      expect(result, isEmpty);
    });

    test('nên fail-closed khi JSON parse ra không phải là mảng', () {
      final input = '{"action": "pos.cancel_bill"}';
      final result = StaffService.parseActionPermissions(input);
      expect(result, isEmpty);
    });

    test('nên fail-closed khi input không phải String hoặc List', () {
      final input = 123;
      final result = StaffService.parseActionPermissions(input);
      expect(result, isEmpty);
    });

    test('nên loại bỏ các phần tử không phải String trong mảng', () {
      final input = ['pos.cancel_bill', 123, null, 'tinhluong.view_all'];
      final result = StaffService.parseActionPermissions(input);
      expect(result, ['pos.cancel_bill', 'tinhluong.view_all']);
    });
  });

  group('StaffService.deriveActionPermsFromModules (Lego Modules)', () {
    test('role có module pos phải tự động có toàn bộ quyền pos.* kể cả checkout', () {
      final perms = StaffService.deriveActionPermsFromModules(['pos']);
      expect(perms.contains('pos.checkout'), isTrue);
      expect(perms.contains('pos.apply_discount'), isTrue);
      expect(perms.contains('pos.cancel_bill'), isTrue);
    });

    test('role có module ban phải tự động có pos.checkout và ban.manage_structure', () {
      final perms = StaffService.deriveActionPermsFromModules(['ban']);
      expect(perms.contains('pos.checkout'), isTrue);
      expect(perms.contains('ban.manage_structure'), isTrue);
    });

    test('role Thu ngân tiếng Việt mới tạo chưa có app_settings vẫn tự động có pos.checkout', () {
      final perms = StaffService.deriveActionPermsFromModules(
        ['pos', 'ban'],
        roleName: 'Thu ngân',
      );
      expect(perms.contains('pos.checkout'), isTrue);
      expect(perms.contains('pos.view_history'), isTrue);
    });

    test('role Quản lý / Manager tự động có toàn bộ kAllActions', () {
      final perms = StaffService.deriveActionPermsFromModules(
        ['pos', 'kho'],
        roleName: 'Quản lý',
      );
      expect(perms.containsAll(kAllActions), isTrue);
    });

    test(
        'kAllActions chỉ chứa 20 quyền vận hành POS (gồm 4 quyền Kho CN), tuyệt đối không chứa ai_boom.*', () {
      expect(kAllActions.length, 20);
      for (final action in kAllActions) {
        expect(action.startsWith('ai_boom.'), isFalse,
            reason: 'kAllActions must not contain AI Boom action: $action');
      }
    });

    test(
        'role Quản lý / Manager tự động có kAllActions nhưng KHÔNG có quyền ai_boom.* nhạy cảm', () {
      final perms = StaffService.deriveActionPermsFromModules(
        ['pos', 'kho'],
        roleName: 'manager',
      );
      expect(perms.containsAll(kAllActions), isTrue);

      // Sensitive AI Boom actions must be omitted (fail-closed)
      const sensitiveAiActions = [
        'ai_boom.sales',
        'ai_boom.inventory',
        'ai_boom.finance',
        'ai_boom.operations',
        'ai_boom.team_shift',
        'ai_boom.all_payroll'
      ];
      for (final sensitive in sensitiveAiActions) {
        expect(perms.contains(sensitive), isFalse, reason: 'Manager must not automatically get $sensitive');
      }
    });

    test(
        'StaffService.parseActionPermissions lọc bỏ toàn bộ ai_boom.* nếu bị chèn vào POS actions',
        () {
      final input = [
        'pos.checkout',
        'ai_boom.sales',
        'ai_boom.all_payroll', 'ban.manage_structure'];
      final parsed = StaffService.parseActionPermissions(input);
      expect(parsed, ['pos.checkout', 'ban.manage_structure']);
      expect(parsed.contains('ai_boom.sales'), isFalse);
      expect(parsed.contains('ai_boom.all_payroll'), isFalse);
    });

    test('role chỉ có kho_pro chỉ có quyền kho, mặc định ẩn giá vốn (kho_pro.view_cost)', () {
      final perms = StaffService.deriveActionPermsFromModules(['kho_pro'], roleName: 'Bếp');
      expect(perms.contains('kho.edit_quantity'), isTrue);
      expect(perms.contains('kho_pro.production_waste'), isTrue);
      expect(perms.contains('kho_pro.view_cost'), isFalse);
      expect(perms.contains('kho_pro.approve_count'), isFalse);
      expect(perms.contains('pos.checkout'), isFalse);
    });
  });
}
