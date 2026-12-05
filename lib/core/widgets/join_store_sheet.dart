// lib/core/widgets/join_store_sheet.dart
// ─────────────────────────────────────────────────────────────────────────────
// Join Store Sheet — Nhập mã quán để kết nối cho nhân viên
// ─────────────────────────────────────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/permission_provider.dart';
import '../providers/session_provider.dart';
import '../services/user_auth_service.dart';

/// Mở bottom sheet nhập mã quán để kết nối.
/// [onSuccess]: callback khi kết nối thành công — caller tự xử lý chuyển trang.
Future<void> showJoinStoreSheet(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onSuccess,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _JoinStoreSheet(ref: ref, onSuccess: onSuccess),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
class _JoinStoreSheet extends StatefulWidget {
  final WidgetRef ref;
  final VoidCallback? onSuccess;
  const _JoinStoreSheet({required this.ref, this.onSuccess});

  @override
  State<_JoinStoreSheet> createState() => _JoinStoreSheetState();
}

class _JoinStoreSheetState extends State<_JoinStoreSheet> {
  final _codeCtrl = TextEditingController();
  bool _loading = false;
  String _error = '';

  static const _navy = Color(0xFF1E1C5E);
  static const _orange = Color(0xFFE85D20);

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = _codeCtrl.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Vui lòng nhập mã quán');
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });

    // Màn gọi (Cài đặt) có thể bị dựng lại lúc đang nhập mật khẩu: giữ kho provider từ đầu.
    final container = ProviderScope.containerOf(context, listen: false);
    final session = widget.ref.read(sessionProvider);
    if (session == null) {
      setState(() {
        _loading = false;
        _error = 'Phiên đăng nhập hết hạn.';
      });
      return;
    }

    final res = await UserAuthService.joinStoreByCode(
      userId: session.userId,
      storeCode: code,
    );

    if (!mounted) return;

    StoreMembership? membership;
    if (res.isSuccess) {
      membership =
          res.membership ??
          StoreMembership(
            storeId: res.storeId!,
            storeName: 'Quán ăn',
            storeCode: res.storeCode!,
            role: 'waiter',
            isOwner: false,
          );
    } else if (res.membership != null && res.storeId?.isNotEmpty == true) {
      // Đã vào quán nhưng chưa có phiên cho quán đó (người đã có quán khác, hoặc exchange JWT
      // thất bại): nhập mật khẩu để cấp phiên, không bắt người dùng join lần thứ hai.
      final pwdCtrl = TextEditingController();
      String? password;
      try {
        password = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Vào quán ${res.membership!.storeName}'),
            content: TextField(
              controller: pwdCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Nhập mật khẩu đăng nhập của bạn',
                border: OutlineInputBorder(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(null),
                child: const Text('Hủy'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(ctx).pop(pwdCtrl.text.trim()),
                child: const Text('Xác nhận'),
              ),
            ],
          ),
        );
      } finally {
        pwdCtrl.dispose();
      }
      if (!mounted) return;
      if (password != null && password.trim().isNotEmpty) {
        final recovered = await UserAuthService.selectStore(
          res.membership!,
          password: password,
          phone: session.phone,
        );
        if (!mounted) return;
        if (recovered) membership = res.membership;
      }
    }

    if (membership != null) {
      final resolvedMembership = membership;
      container.read(sessionProvider.notifier).updateStore(resolvedMembership);
      container.invalidate(userActionPermsProvider);
      final navigator = Navigator.of(context);
      navigator.pop(); // đóng sheet

      // Hiển thị dialog thông báo thành công
      showDialog(
        context: navigator.context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                color: Color(0xFF2E7D32),
                size: 28,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Kết nối thành công!',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Bạn đã tham gia thành công vào quán "${resolvedMembership.storeName}".',
                style: const TextStyle(
                  fontSize: 14,
                  color: Color(0xFF2D2B8A),
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3E0),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFFE85D20).withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '• Quán làm việc: ${resolvedMembership.storeName}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFE85D20),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '• Mã quán: ${resolvedMembership.storeCode}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E1C5E),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Ứng dụng đã tự động chuyển phiên làm việc và cập nhật danh sách Module & Quyền hạn của bạn tại quán này.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF5A5260),
                  height: 1.4,
                ),
              ),
            ],
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1E1C5E),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('Bắt đầu làm việc'),
            ),
          ],
        ),
      );

      widget.onSuccess?.call();
    } else {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = res.errorMessage ?? 'Có lỗi xảy ra, thử lại sau.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Đẩy sheet lên khi bàn phím mở
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 24),

            // Icon lớn minh hoạ
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF1E1C5E), Color(0xFFFF6B35)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: _navy.withValues(alpha: 0.2),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: const Icon(
                Icons.qr_code_scanner_rounded,
                color: Colors.white,
                size: 36,
              ),
            ),
            const SizedBox(height: 16),

            // Tiêu đề
            const Text(
              'Kết nối vào quán',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: _navy,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Nhập mã quán do chủ quán cung cấp (ví dụ: QN-XXXX)',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Color(0xFF9E9085)),
            ),
            const SizedBox(height: 24),

            // Ô nhập mã quán
            TextField(
              controller: _codeCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: _navy,
                letterSpacing: 2,
              ),
              decoration: InputDecoration(
                labelText: 'Mã kết nối quán',
                hintText: 'QN-XXXX',
                prefixIcon: const Icon(Icons.vpn_key_rounded, color: _orange),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFE0D8CC)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFE0D8CC)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: _orange, width: 1.8),
                ),
                errorText: _error.isEmpty ? null : _error,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 20),

            // Nút kết nối
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: _loading ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _orange,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: _orange.withValues(alpha: 0.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 0,
                ),
                child: _loading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2.5,
                        ),
                      )
                    : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.link_rounded, size: 20),
                          SizedBox(width: 8),
                          Text(
                            'Kết nối ngay',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
