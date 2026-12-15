import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/providers/session_provider.dart';
import '../core/providers/permission_provider.dart';
import '../core/services/staff_service.dart';
import '../core/services/drive_service.dart';
import '../core/services/store_auth_service.dart';
import '../modules/tinhluong/repository/shift_template_repository.dart';
import '../modules/tinhluong/repository/staff_salary_config_repository.dart';
import '../modules/tinhluong/repository/tinhluong_repository.dart';
import '../core/repositories/module_repository.dart';
import '../core/providers/app_providers.dart';
import '../core/utils/money_formatter.dart' show fmtVnd;
import '../core/utils/watermark_helper.dart';
import '../core/utils/app_logger.dart';
import '../core/utils/shift_schedule_utils.dart';
import '../shared/widgets/fnb_time_picker_sheet.dart';
import 'shift_adjustment_sheets.dart';

const _kNavy = Color(0xFF1C2151);
const _kBg = Color(0xFFF5F7FF);
const _kMuted = Color(0xFF9E9085);
const _kGreen = Color(0xFF16A34A);
const _kRed = Color(0xFFDC2626);
const _kOrange = Color(0xFFEA580C);

// ── Providers ─────────────────────────────────────────────────────────────────

final _realtimeEarningsProvider =
    FutureProvider.autoDispose<RealtimeMonthlyEarnings?>((ref) async {
      final s = ref.watch(sessionProvider);
      if (s == null || s.storeId == null) return null;
      return TinhLuongRepository.fetchRealtimeMonthlyEarnings(
        storeId: s.storeId!,
        userId: s.userId,
      );
    });

/// Ngưỡng tăng ca (giờ) theo cấu hình lương của từng nhân viên — giống cách Lương tính
/// (`calculateSingleShiftEarnings`: OT khi tổng giờ > ngưỡng, mặc định 8). Trước đây màn
/// Chấm công cố định 8 giờ → ca vượt ngưỡng nhỏ hơn 8 không duyệt được ở đây mà vẫn chặn gửi kỳ lương.
final _otThresholdProvider =
    FutureProvider.autoDispose.family<double, String>((ref, userId) async {
  final cfg = await StaffSalaryConfigRepo.fetchByUserId(userId);
  return cfg?.otThresholdHours ?? 8.0;
});

bool _auditDialogOpening = false;

/// Cấu hình lương toàn quán (dùng để xem trước tiền công khi quản lý chỉnh ca).
final _storeSalaryConfigsProvider =
    FutureProvider.autoDispose<Map<String, StaffSalaryConfig>>((ref) async {
      final modules = ref.watch(activeModulesProvider).value ?? const [];
      final payrollOn = modules.any((m) => m.id == 'tinhluong' && m.isActive);
      if (!payrollOn) return const {};
      final perms = ref.watch(userActionPermsProvider).value ?? const <String>{};
      if (!perms.contains('tinhluong.view_all')) return const {};
      final list = await StaffSalaryConfigRepo.fetchAll();
      return {for (final c in list) c.userId: c};
    });

/// Ca có giờ tăng ca theo đúng quy tắc của Lương (tính cả phút cộng/trừ của quản lý).
bool shiftHasOvertime(ShiftRecord shift, double thresholdHours) =>
    shift.clockOut != null && shift.billableMinutes / 60.0 > thresholdHours;

final _myShiftsProvider = FutureProvider.autoDispose<List<ShiftRecord>>((
  ref,
) async {
  final s = ref.watch(sessionProvider);
  if (s?.storeId == null) {
    debugPrint(
      '[ChamCong] ⚠️ storeId=null | userId=${s?.userId} | role=${s?.role} | isOwner=${s?.isOwner}',
    );
    return [];
  }
  final isManager = StaffService.isAttendanceManagerRole(
    isOwner: s!.isOwner,
    role: s.role,
  );
  debugPrint(
    '[ChamCong] getShifts → storeId=${s.storeId} | isManager=$isManager | role=${s.role}',
  );
  // Tự động cắt các ca treo quá hạn (khung ca + 2h hoặc trần 14h) trước khi tải lịch sử
  await StaffService.autoCloseStaleShifts(
    storeId: s.storeId!,
    userId: isManager ? null : s.userId,
  );
  final result = await StaffService.getShifts(
    storeId: s.storeId!,
    userId: isManager ? null : s.userId,
    limit: isManager ? 300 : 30,
  );
  debugPrint('[ChamCong] getShifts ← ${result.length} ca');
  return result;
});

final _storeLocationProvider = FutureProvider.autoDispose<Map<String, dynamic>>(
  (ref) async {
    final session = ref.watch(sessionProvider);
    final repo = AppSettingsRepository(session?.storeId);
    final cfg = await repo.getAttendanceConfig();
    return {
      'lat': cfg.lat,
      'lng': cfg.lng,
      'radius': cfg.radius,
      'address': cfg.address,
    };
  },
);

// ── Screen ────────────────────────────────────────────────────────────────────
class ChamCongScreen extends ConsumerStatefulWidget {
  const ChamCongScreen({super.key});
  @override
  ConsumerState<ChamCongScreen> createState() => _ChamCongScreenState();
}

class _ChamCongScreenState extends ConsumerState<ChamCongScreen>
    with SingleTickerProviderStateMixin {
  bool _loading = false;
  Timer? _durationTimer;
  Duration _elapsed = Duration.zero;
  late AnimationController _pulseCtrl;
  late Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(
      begin: 1.0,
      end: 1.14,
    ).animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));

    // Cleanup ảnh điểm danh cũ > 60 ngày (chỉ Supabase fallback)
    // Google Drive giữ vĩnh viễn — là bằng chứng pháp lý dài hạn
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final session = ref.read(sessionProvider);
      final storeId = session?.storeId;
      if (storeId != null) {
        // Supabase fallback cleanup
        SupabaseStorageFallbackCleanup.cleanupOldAttendancePhotos(
          storeId: storeId,
          retentionDays: 90,
        );
        // Google Drive cleanup (sử dụng cùng service account chấm công)
        DriveService.cleanupOldDrivePhotos(storeId: storeId, retentionDays: 90);
      }
    });
  }

  void _startDurationTimer(DateTime clockIn) {
    if (_durationTimer?.isActive == true) return; // đã chạy rồi
    _elapsed = DateTime.now().difference(clockIn);
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted)
        setState(() => _elapsed = DateTime.now().difference(clockIn));
    });
  }

  void _stopDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = null;
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _durationTimer?.cancel();
    super.dispose();
  }

  bool get _isManager {
    final s = ref.read(sessionProvider);
    if (s == null) return false;
    return StaffService.isAttendanceManagerRole(
      isOwner: s.isOwner,
      role: s.role,
    );
  }

  Future<void> _showLocationSettingsDialog(BuildContext context) async {
    final session = ref.read(sessionProvider);
    final storeId = session?.storeId ?? (await StoreAuthService.getStoreInfo())['store_id'];
    if (storeId == null || storeId.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Vui lòng chọn cửa hàng trước khi thiết lập định vị.'),
          ),
        );
      }
      return;
    }

    AttendanceConfig cfg = const AttendanceConfig();
    try {
      final repo = AppSettingsRepository(storeId);
      cfg = await repo.getAttendanceConfig();
    } catch (e) {
      debugPrint('[ChamCongScreen] Error getting attendance config: $e');
    }
    final initialLat = cfg.lat;
    final initialLng = cfg.lng;
    final initialAddr = cfg.address;
    final initialRadius = cfg.radius;

    if (!mounted) return;

    final repo = AppSettingsRepository(storeId);
    double? currentLat = initialLat;
    double? currentLng = initialLng;
    String? currentAddr = initialAddr;
    final latCtrl = TextEditingController(
      text: initialLat != null ? initialLat.toStringAsFixed(6) : '',
    );
    final lngCtrl = TextEditingController(
      text: initialLng != null ? initialLng.toStringAsFixed(6) : '',
    );
    final radiusCtrl = TextEditingController(
      text: (initialRadius.isFinite && initialRadius > 0)
          ? (initialRadius % 1 == 0
              ? initialRadius.toInt().toString()
              : initialRadius.toString())
          : '200',
    );
    final addrCtrl = TextEditingController(
      text: initialAddr ?? '',
    );

    try {
      await showDialog(
        context: context,
        builder: (ctx) {
          bool isLocating = false;
          bool isSaving = false;

          return StatefulBuilder(
            builder: (context, setDialogState) {
              void safeSetDialogState(VoidCallback fn) {
                if (ctx.mounted) {
                  setDialogState(fn);
                }
              }

              final parsedRadiusPreview =
                  double.tryParse(radiusCtrl.text.trim().replaceAll(',', '.'));
              final previewRadius = (parsedRadiusPreview != null &&
                      parsedRadiusPreview.isFinite &&
                      parsedRadiusPreview > 0)
                  ? parsedRadiusPreview.round()
                  : (initialRadius.isFinite && initialRadius > 0
                      ? initialRadius.round()
                      : 200);

              return AlertDialog(
                backgroundColor: Colors.white,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                title: const Row(
                  children: [
                    Icon(Icons.location_on_rounded, color: _kNavy),
                    SizedBox(width: 8),
                    Text(
                      'Định vị của quán',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                        color: _kNavy,
                      ),
                    ),
                  ],
                ),
                content: SizedBox(
                  width: 440,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Thiết lập toạ độ chuẩn của quán để xác thực khoảng cách chấm công của nhân viên.',
                          style: TextStyle(fontSize: 12, color: _kMuted),
                        ),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: _kNavy.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _kNavy.withValues(alpha: 0.1),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'VỊ TRÍ HIỆN HÀNH / ĐANG THIẾT LẬP:',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: _kNavy,
                                ),
                              ),
                              const SizedBox(height: 6),
                              if (currentLat != null && currentLng != null) ...[
                                Text(
                                  'Tọa độ: ${currentLat!.toStringAsFixed(6)}, ${currentLng!.toStringAsFixed(6)}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Địa chỉ: ${currentAddr?.isNotEmpty == true ? currentAddr : "Chưa lấy địa chỉ"}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF374151),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Bán kính: ${previewRadius}m',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF374151),
                                  ),
                                ),
                              ] else ...[
                                const Text(
                                  'Chưa thiết lập vị trí cho quán này.',
                                  style: TextStyle(fontSize: 12, color: _kRed),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        // Nút cập nhật vị trí quán tại đây
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _kNavy,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: isLocating || isSaving
                                ? null
                                : () async {
                                    safeSetDialogState(() => isLocating = true);
                                    try {
                                      if (!kIsWeb) {
                                        final serviceEnabled =
                                            await Geolocator.isLocationServiceEnabled();
                                        if (!serviceEnabled) {
                                          safeSetDialogState(() => isLocating = false);
                                          if (ctx.mounted) {
                                            ScaffoldMessenger.of(ctx).showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'Dịch vụ định vị (GPS) trên thiết bị đang tắt. Vui lòng bật GPS hoặc nhập toạ độ thủ công.',
                                                ),
                                              ),
                                            );
                                          }
                                          return;
                                        }
                                      }

                                      LocationPermission perm =
                                          await Geolocator.checkPermission();
                                      if (perm == LocationPermission.denied) {
                                        perm = await Geolocator.requestPermission();
                                      }
                                      if (perm == LocationPermission.denied ||
                                          perm == LocationPermission.deniedForever) {
                                        safeSetDialogState(() => isLocating = false);
                                        if (ctx.mounted) {
                                          ScaffoldMessenger.of(ctx).showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Quyền truy cập vị trí bị từ chối. Vui lòng cấp quyền hoặc nhập toạ độ thủ công.',
                                              ),
                                            ),
                                          );
                                        }
                                        return;
                                      }

                                      final pos = await Geolocator.getCurrentPosition(
                                        locationSettings: const LocationSettings(
                                          accuracy: LocationAccuracy.high,
                                        ),
                                      ).timeout(const Duration(seconds: 12));

                                      // Trích xuất toạ độ độc lập, bảo đảm không bị crash nếu geocoding lỗi
                                      currentLat = pos.latitude;
                                      currentLng = pos.longitude;
                                      latCtrl.text = pos.latitude.toStringAsFixed(6);
                                      lngCtrl.text = pos.longitude.toStringAsFixed(6);

                                      String? addr;
                                      // Geocoding chỉ khả dụng trên mobile (Android/iOS), bỏ qua trên Web để tránh MissingPluginException
                                      if (!kIsWeb) {
                                        try {
                                          final marks = await placemarkFromCoordinates(
                                            pos.latitude,
                                            pos.longitude,
                                          ).timeout(const Duration(seconds: 4));
                                          if (marks.isNotEmpty) {
                                            final m = marks.first;
                                            addr = [
                                              m.street,
                                              m.subAdministrativeArea,
                                              m.administrativeArea,
                                            ].where((s) => s != null && s.isNotEmpty).join(', ');
                                          }
                                        } catch (geoErr) {
                                          debugPrint('[ChamCong] Geocoding error (non-fatal): $geoErr');
                                        }
                                      }

                                      if (addr != null && addr.isNotEmpty) {
                                        currentAddr = addr;
                                        addrCtrl.text = addr;
                                      } else if (addrCtrl.text.isEmpty) {
                                        currentAddr = 'Toạ độ: ${pos.latitude.toStringAsFixed(6)}, ${pos.longitude.toStringAsFixed(6)}';
                                        addrCtrl.text = currentAddr!;
                                      }

                                      safeSetDialogState(() {
                                        isLocating = false;
                                      });
                                    } catch (e) {
                                      safeSetDialogState(() => isLocating = false);
                                      if (ctx.mounted) {
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'Lỗi lấy vị trí GPS: $e. Bạn có thể nhập toạ độ thủ công.',
                                            ),
                                          ),
                                        );
                                      }
                                    }
                                  },
                            icon: isLocating
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.my_location_rounded, size: 16),
                            label: Text(
                              isLocating
                                  ? 'Đang lấy vị trí...'
                                  : 'Lấy vị trí hiện tại của quán',
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'HIỆU CHỈNH HOẶC NHẬP TOẠ ĐỘ THỦ CÔNG:',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _kNavy,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: latCtrl,
                                keyboardType: const TextInputType.numberWithOptions(
                                  decimal: true,
                                  signed: true,
                                ),
                                decoration: InputDecoration(
                                  labelText: 'Vĩ độ (Latitude)',
                                  hintText: 'VD: 10.776889',
                                  prefixIcon: const Icon(Icons.north_rounded, size: 16),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onChanged: (v) {
                                  final p = double.tryParse(v.trim().replaceAll(',', '.'));
                                  safeSetDialogState(() {
                                    currentLat = (p != null &&
                                            p.isFinite &&
                                            p >= -90 &&
                                            p <= 90)
                                        ? p
                                        : null;
                                  });
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: lngCtrl,
                                keyboardType: const TextInputType.numberWithOptions(
                                  decimal: true,
                                  signed: true,
                                ),
                                decoration: InputDecoration(
                                  labelText: 'Kinh độ (Longitude)',
                                  hintText: 'VD: 106.700806',
                                  prefixIcon: const Icon(Icons.east_rounded, size: 16),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onChanged: (v) {
                                  final p = double.tryParse(v.trim().replaceAll(',', '.'));
                                  safeSetDialogState(() {
                                    currentLng = (p != null &&
                                            p.isFinite &&
                                            p >= -180 &&
                                            p <= 180)
                                        ? p
                                        : null;
                                  });
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: addrCtrl,
                          decoration: InputDecoration(
                            labelText: 'Địa chỉ / Ghi chú vị trí quán',
                            hintText: 'VD: 123 Lê Lợi, P. Bến Nghé, Quận 1',
                            prefixIcon: const Icon(Icons.place_outlined, size: 16),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onChanged: (v) {
                            safeSetDialogState(() {
                              currentAddr = v.trim();
                            });
                          },
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: radiusCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Bán kính cho phép (mét)',
                            hintText: 'Mặc định: 200',
                            prefixIcon: const Icon(Icons.radar_rounded, size: 16),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onChanged: (_) => safeSetDialogState(() {}),
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Hủy', style: TextStyle(color: _kMuted)),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: isSaving
                        ? null
                        : () async {
                            final parsedLat =
                                double.tryParse(latCtrl.text.trim().replaceAll(',', '.'));
                            final parsedLng =
                                double.tryParse(lngCtrl.text.trim().replaceAll(',', '.'));
                            final parsedRadius =
                                double.tryParse(radiusCtrl.text.trim().replaceAll(',', '.'));

                            if (parsedLat == null || !parsedLat.isFinite ||
                                parsedLng == null || !parsedLng.isFinite) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Vui lòng nhập hoặc lấy toạ độ vĩ độ/kinh độ hợp lệ.',
                                  ),
                                ),
                              );
                              return;
                            }

                            if (parsedLat < -90 || parsedLat > 90) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text('Vĩ độ không hợp lệ (-90 đến 90).'),
                                ),
                              );
                              return;
                            }

                            if (parsedLng < -180 || parsedLng > 180) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text('Kinh độ không hợp lệ (-180 đến 180).'),
                                ),
                              );
                              return;
                            }

                            if (parsedRadius == null || !parsedRadius.isFinite || parsedRadius <= 0) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text('Bán kính cho phép phải là số lớn hơn 0 mét.'),
                                ),
                              );
                              return;
                            }

                            safeSetDialogState(() => isSaving = true);
                            try {
                              final addrText = addrCtrl.text.trim();
                              final effectiveAddr = addrText.isNotEmpty
                                  ? addrText
                                  : (currentAddr?.isNotEmpty == true
                                      ? currentAddr!
                                      : 'Toạ độ (${parsedLat.toStringAsFixed(5)}, ${parsedLng.toStringAsFixed(5)})');

                              await repo.saveAttendanceConfig(
                                lat: parsedLat,
                                lng: parsedLng,
                                address: effectiveAddr,
                                radius: parsedRadius,
                              );

                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Đã lưu cấu hình định vị của quán.'),
                                  ),
                                );
                                ref.invalidate(_storeLocationProvider);
                                ref.invalidate(_myShiftsProvider);
                              }
                              if (ctx.mounted) {
                                Navigator.pop(ctx);
                              }
                            } catch (e, st) {
                              AppLogger.error('chamcong_screen', 'Lỗi lưu cấu hình chấm công: $e', e, st);
                              safeSetDialogState(() => isSaving = false);
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  const SnackBar(
                                    content: Text('Lưu cấu hình thất bại. Hãy chụp lại báo chủ app.'),
                                  ),
                                );
                              }
                            }
                          },
                    child: isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : const Text('Lưu cài đặt'),
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      latCtrl.dispose();
      lngCtrl.dispose();
      radiusCtrl.dispose();
      addrCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    if (session == null)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final name = session.displayName ?? '';
    final date = DateFormat('EEEE, dd/MM/yyyy', 'vi').format(DateTime.now());

    final mainBody = CustomScrollView(
      slivers: [
        _buildAppBar(name, date),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 100),
            child: _isManager ? const _ManagerView() : _buildStaffView(),
          ),
        ),
      ],
    );

    return Scaffold(
      backgroundColor: _kBg,
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth > 700) {
            return Row(
              children: [
                Expanded(flex: 3, child: mainBody),
                SizedBox(
                  width: 280,
                  child: _ChamCongRightPanel(
                    shiftsAsync: ref.watch(_myShiftsProvider),
                  ),
                ),
              ],
            );
          }
          return mainBody;
        },
      ),
    );
  }

  Widget _buildAppBar(String name, String date) => SliverAppBar(
    expandedHeight: 110,
    pinned: true,
    backgroundColor: _kNavy,
    actions: _isManager
        ? [
            IconButton(
              icon: const Icon(Icons.settings_outlined, color: Colors.white),
              tooltip: 'Cài đặt định vị quán',
              onPressed: () => _showLocationSettingsDialog(context),
            ),
          ]
        : null,
    flexibleSpace: FlexibleSpaceBar(
      titlePadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      title: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                name.isNotEmpty ? name[0].toUpperCase() : '?',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 13,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Chấm công',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                Text(
                  date,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      background: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF1C2151), Color(0xFF0284C7)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
      ),
    ),
  );

  // ── Staff View ───────────────────────────────────────────────────────────────
  Widget _buildStaffView() {
    final openAsync = ref.watch(openShiftCCProvider);
    final shiftsAsync = ref.watch(_myShiftsProvider);

    return openAsync.when(
      loading: () => const _ClockSkeleton(),
      error: (_, __) => const SizedBox.shrink(),
      data: (open) {
        if (open != null) {
          final clockIn = DateTime.parse(open['clock_in'] as String).toLocal();
          _startDurationTimer(clockIn);
        } else {
          _stopDurationTimer();
        }
        final isClockedIn = open != null;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const _StaffRealtimeEarningsCard(),

            // ── Circular clock button ──
            _ClockButton(
              isClockedIn: isClockedIn,
              elapsed: _elapsed,
              pulseAnim: _pulseAnim,
              loading: _loading,
              onTap: () => _handleClockAction(open),
            ),

            // ── Stats ──
            shiftsAsync.when(
              loading: () => const SizedBox.shrink(),
              error: (_, __) => const SizedBox.shrink(),
              data: (list) => _StatsRow(shifts: list, openShift: open),
            ),
            const SizedBox(height: 24),
            // ── History ──
            Row(
              children: [
                const Text(
                  'Lịch sử ca',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: _kNavy,
                  ),
                ),
                const Spacer(),
                shiftsAsync.maybeWhen(
                  data: (l) => Text(
                    '${l.length} ca',
                    style: const TextStyle(fontSize: 12, color: _kMuted),
                  ),
                  orElse: () => const SizedBox.shrink(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            shiftsAsync.when(
              loading: () =>
                  const Center(child: CircularProgressIndicator(color: _kNavy)),
              error: (e, _) => Text('Lỗi: $e'),
              data: (list) => list.isEmpty
                  ? const _EmptyShifts()
                  : Column(
                      children: list.map((s) => _ShiftRow(shift: s)).toList(),
                    ),
            ),
          ],
        );
      },
    );
  }

  // ── Clock in/out action ──────────────────────────────────────────────────────
  Future<void> _handleClockAction(Map<String, dynamic>? openShift) async {
    if (_loading) return;
    final isClockedIn = openShift != null;
    HapticFeedback.mediumImpact();

    // ── RA CA: chỉ cần xác nhận, không chụp ảnh ─────────────────────────────
    if (isClockedIn) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Row(
            children: [
              Icon(Icons.logout_rounded, color: _kRed, size: 22),
              SizedBox(width: 8),
              Text(
                'Xác nhận ra ca',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ],
          ),
          content: Text(
            'Ra ca lúc ${DateFormat('HH:mm').format(DateTime.now())}?\nThời gian làm việc và tiền ca sẽ được ghi nhận tự động.',
            style: const TextStyle(fontSize: 14, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Huỷ', style: TextStyle(color: _kMuted)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: _kRed,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text(
                'Ra ca',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true) return;

      setState(() => _loading = true);
      try {
        final session = ref.read(sessionProvider);
        if (session == null) {
          setState(() => _loading = false);
          return;
        }

        final String shiftId = openShift['id'] as String;
        final DateTime clockInTime = DateTime.parse(
          openShift['clock_in'] as String,
        ).toLocal();
        final updatedRow = await StaffService.clockOut(shiftId);
        final DateTime clockOutTime = updatedRow?['clock_out'] != null
            ? (DateTime.tryParse(updatedRow!['clock_out'].toString())?.toLocal() ??
                  DateTime.now())
            : DateTime.now();
        final bool wasForgot =
            (updatedRow?['is_forgot_clockout'] as bool?) ?? false;
        final DateTime? autoClosedAt = updatedRow?['auto_closed_at'] != null
            ? DateTime.tryParse(updatedRow!['auto_closed_at'].toString())
                  ?.toLocal()
            : null;
        final String serverNote =
            (updatedRow?['note'] as String?) ??
            (openShift['note'] as String? ?? '');

        // Fetch salary config & calculate single shift earnings
        final config = await StaffSalaryConfigRepo.fetchByUserId(
          session.userId,
        );
        final shiftRecord = ShiftRecord(
          id: shiftId,
          userId: session.userId,
          userName: session.displayName ?? '',
          clockIn: clockInTime,
          clockOut: clockOutTime,
          source: openShift['source'] as String? ?? 'mobile',
          note: serverNote,
          isForgotClockout: wasForgot,
          autoClosedAt: autoClosedAt,
        );

        final calcResult = TinhLuongRepository.calculateSingleShiftEarnings(
          shift: shiftRecord,
          config: config,
        );

        ref.invalidate(openShiftCCProvider);
        ref.invalidate(_myShiftsProvider);
        ref.invalidate(_realtimeEarningsProvider);

        RealtimeMonthlyEarnings? updatedMonthly;
        if (session.storeId != null) {
          updatedMonthly =
              await TinhLuongRepository.fetchRealtimeMonthlyEarnings(
                storeId: session.storeId!,
                userId: session.userId,
              );
        }

        if (mounted) {
          _showClockOutEarningsDialog(context, calcResult, updatedMonthly);
        }

        // 📡 Broadcast — gửi trên channel shifts:storeId để nhan_vien_screen cập nhật ngay
        try {
          final ch = Supabase.instance.client.channel(
            'shifts:${session.storeId}',
          );
          await ch.subscribe();
          await ch.sendBroadcastMessage(
            event: 'shift_changed',
            payload: {'action': 'clock_out'},
          );
          await Future.delayed(const Duration(milliseconds: 100));
          await ch.unsubscribe();
        } catch (_) {}
      } catch (e) {
        if (mounted) setState(() => _loading = false);
      } finally {
        if (mounted) setState(() => _loading = false);
      }
      return;
    }

    // ── VÀO CA: chụp ảnh trực tiếp + GPS (BẮT BUỘC CÓ ẢNH LIVE) ──────────────
    setState(() => _loading = true);
    try {
      // 1. CHỤP ẢNH SỐNG TRỰC TIẾP QUA CAMERA (BẮT BUỘC - CHỐNG GIAN LẬN)
      File? file;
      Uint8List? bytes;
      try {
        final picker = ImagePicker();
        final xfile = await picker
            .pickImage(
              source: ImageSource.camera,
              preferredCameraDevice: CameraDevice.front,
              imageQuality: 50,
              maxWidth: 600,
            )
            .timeout(const Duration(seconds: 45));
        if (xfile != null) {
          bytes = await xfile.readAsBytes();
          if (!kIsWeb) file = File(xfile.path);
        }
      } on TimeoutException {
        debugPrint('[ChamCong] Front camera timeout');
      } catch (e) {
        debugPrint('[ChamCong] Front camera error: $e');
      }

      // Fallback: Thử chụp bằng camera mặc định (nếu camera trước lỗi)
      if (bytes == null) {
        try {
          final picker = ImagePicker();
          final xfile = await picker.pickImage(
            source: ImageSource.camera,
            imageQuality: 50,
            maxWidth: 600,
          );
          if (xfile != null) {
            bytes = await xfile.readAsBytes();
            if (!kIsWeb) file = File(xfile.path);
          }
        } catch (e2) {
          debugPrint('[ChamCong] Default camera error: $e2');
        }
      }

      // ❌ CHỐNG GIAN LẬN: BẮT BUỘC PHẢI CHỤP ẢNH TRỰC TIẾP BẰNG CAMERA
      // Cấm tuyệt đối chọn ảnh có sẵn từ thư viện hoặc điểm danh không có ảnh
      if (bytes == null) {
        setState(() => _loading = false);
        if (mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: const Row(
                children: [
                  Icon(Icons.gavel_rounded, color: Colors.red, size: 24),
                  SizedBox(width: 8),
                  Text('Yêu cầu chụp ảnh trực tiếp'),
                ],
              ),
              content: const Text(
                'Để chống gian lận điểm danh, hệ thống yêu cầu nhân viên bắt buộc phải chụp ảnh selfie trực tiếp từ camera tại quán.\n\n'
                '• Không hỗ trợ chọn ảnh sẵn từ thư viện.\n'
                '• Không hỗ trợ điểm danh không có ảnh.\n\n'
                'Vui lòng cấp quyền truy cập máy ảnh và thực hiện chụp ảnh thực tế để vào ca!',
              ),
              actions: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Đã hiểu'),
                ),
              ],
            ),
          );
        }
        return; // Dừng ngay lập tức — KHÔNG CHO PHÉP VÀO CA NẾU KHÔNG CÓ ẢNH LIVE
      }

      // 2. Lấy GPS — medium accuracy để nhanh hơn, timeout 5s
      String? address;
      double? lat, lng;
      try {
        final perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          await Geolocator.requestPermission();
        }
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
          ),
        ).timeout(const Duration(seconds: 5));
        lat = pos.latitude;
        lng = pos.longitude;
        if (!kIsWeb) {
          try {
            final marks = await placemarkFromCoordinates(
              lat,
              lng,
            ).timeout(const Duration(seconds: 3));
            if (marks.isNotEmpty) {
              final m = marks.first;
              address = [
                m.street,
                m.subAdministrativeArea,
                m.administrativeArea,
              ].where((s) => s != null && s.isNotEmpty).join(', ');
            }
          } catch (_) {}
        }
      } catch (_) {} // GPS là optional

      // ── XÁC THỰC KHOẢNG CÁCH ──
      final session = ref.read(sessionProvider);
      if (session == null) {
        setState(() => _loading = false);
        return;
      }
      AttendanceConfig storeConfig = const AttendanceConfig();
      try {
        final repo = AppSettingsRepository(session.storeId);
        storeConfig = await repo.getAttendanceConfig();
      } catch (e) {
        debugPrint('[ChamCongScreen] Failed to load store attendance config: $e');
      }
      final storeLat = storeConfig.lat;
      final storeLng = storeConfig.lng;
      final storeRadius = storeConfig.radius;

      if (storeLat != null &&
          storeLng != null &&
          lat != null &&
          lng != null &&
          storeLat.isFinite &&
          storeLng.isFinite &&
          lat.isFinite &&
          lng.isFinite) {
        final distance = Geolocator.distanceBetween(
          lat,
          lng,
          storeLat,
          storeLng,
        );
        if (distance.isFinite && distance > storeRadius) {
          if (mounted) {
            final distanceMeters = distance.round();
            final storeRadiusMeters =
                storeRadius.isFinite ? storeRadius.round() : 200;
            final confirmCC = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                title: const Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: _kOrange,
                      size: 24,
                    ),
                    SizedBox(width: 8),
                    Text('Định vị lệch phạm vi'),
                  ],
                ),
                content: Text(
                  'Hệ thống phát hiện bạn đang cách quán khoảng ${distanceMeters}m '
                  '(vượt quá giới hạn ${storeRadiusMeters}m).\n\n'
                  'Ca chấm công này của bạn sẽ bị gắn cờ "Lệch vị trí" gửi đến chủ quán. Bạn có muốn tiếp tục?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Hủy', style: TextStyle(color: _kNavy)),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kOrange,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Tiếp tục'),
                  ),
                ],
              ),
            );
            if (confirmCC != true) {
              setState(() => _loading = false);
              return;
            }
          }
        }
      }

      // Không cần vẽ Watermark vào ảnh để giữ tốc độ điểm danh siêu nhanh
      if (bytes != null && !kIsWeb) {
        final tempDir = Directory.systemTemp;
        final tempFile = File('${tempDir.path}/temp_clockin.jpg');
        await tempFile.writeAsBytes(bytes);
        file = tempFile;
      }

      final ts = DateFormat('yyyy-MM-dd_HH-mm').format(DateTime.now());
      final safeName = SupabaseStorageFallback.sanitizeKey(
        session.displayName.replaceAll(' ', '_'),
      );
      final fileName = '${ts}_$safeName.jpg';
      final subFolder = DateFormat('yyyy-MM').format(DateTime.now());

      // 3. Upload ảnh (bắt buộc thành công 100%)
      String? photoUrl;
      String? driveFileId;
      if (bytes != null) {
        if (kIsWeb) {
          photoUrl = await SupabaseStorageFallback.uploadPhoto(
            storeId: session.storeId ?? '',
            photoBytes: bytes,
            fileName: fileName,
          );
        } else {
          if (file != null) {
            final driveResult = await DriveService.uploadPhoto(
              storeId: session.storeId ?? '',
              photoFile: file,
              fileName: fileName,
              subFolder: subFolder,
            );
            if (driveResult != null) {
              driveFileId = driveResult.fileId;
              photoUrl = driveResult.viewLink;
            } else {
              photoUrl = await SupabaseStorageFallback.uploadPhoto(
                storeId: session.storeId ?? '',
                photoBytes: bytes,
                fileName: fileName,
              );
            }
          } else {
            photoUrl = await SupabaseStorageFallback.uploadPhoto(
              storeId: session.storeId ?? '',
              photoBytes: bytes,
              fileName: fileName,
            );
          }
        }
      }

      // ❌ CHỐNG LỖI MẤT ẢNH: Nếu upload thất bại (photoUrl == null), dừng ngay không cho ghi ca rỗng
      if (photoUrl == null || photoUrl.isEmpty) {
        setState(() => _loading = false);
        if (mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: const Row(
                children: [
                  Icon(Icons.cloud_off_rounded, color: _kOrange, size: 24),
                  SizedBox(width: 8),
                  Text('Tải ảnh thất bại'),
                ],
              ),
              content: const Text(
                'Tải ảnh selfie lên hệ thống không thành công do kết nối mạng yếu hoặc gián đoạn.\n\n'
                'Vui lòng kiểm tra lại kết nối Wifi/4G và thực hiện bấm điểm danh lại để đảm bảo ảnh selfie được lưu đầy đủ!',
              ),
              actions: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Thử lại'),
                ),
              ],
            ),
          );
        }
        return;
      }

      // 4. Ghi DB vào ca
      final shiftId = await StaffService.clockIn(
        session.userId,
        session.storeId ?? '',
        userName: session.displayName,
        photoUrl: photoUrl,
        latitude: lat,
        longitude: lng,
        address: address,
        driveFileId: driveFileId,
      );

      // ‼️ FIX Bug #25: Phát hiện đi muộn ngay sau clockIn
      // detectLateArrival so sánh giờ vào ca với ca được phân công hôm đó
      if (shiftId != null) {
        try {
          final lateResult = await ShiftTemplateRepository.detectLateArrival(
            storeId: session.storeId ?? '',
            userId: session.userId,
            clockInTime: DateTime.now(), // giờ local
          );
          if (lateResult.isLate) {
            // Update is_late và late_minutes vào DB để aggregateShifts tính đúng
            await Supabase.instance.client
                .from('staff_shifts')
                .update({
                  'is_late': true,
                  'late_minutes': lateResult.lateMinutes,
                  'assignment_id': lateResult.assignmentId,
                })
                .eq('id', shiftId);
          }
        } catch (_) {} // silent fail — late detection không block clock-in
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.login_rounded, color: Colors.white, size: 18),
                const SizedBox(width: 10),
                Text(
                  'Đã vào ca lúc ${DateFormat('HH:mm').format(DateTime.now())}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            backgroundColor: _kGreen,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            duration: const Duration(milliseconds: 2500),
            margin: const EdgeInsets.all(16),
          ),
        );
      }

      ref.invalidate(openShiftCCProvider);
      ref.invalidate(_myShiftsProvider);

      // 📡 Broadcast — gửi trên channel shifts:storeId để nhan_vien_screen cập nhật ngay
      try {
        final ch = Supabase.instance.client.channel(
          'shifts:${session.storeId}',
        );
        await ch.subscribe();
        await ch.sendBroadcastMessage(
          event: 'shift_changed',
          payload: {'action': 'clock_in'},
        );
        await Future.delayed(const Duration(milliseconds: 100));
        await ch.unsubscribe();
      } catch (_) {}
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
}

// ── Manager view ─────────────────────────────────────────────────────────────
class _ManagerView extends ConsumerStatefulWidget {
  const _ManagerView();
  @override
  ConsumerState<_ManagerView> createState() => _ManagerViewState();
}

class _ManagerViewState extends ConsumerState<_ManagerView> {
  int _filterIdx = 0;
  DateTime _weekStart = _mondayOf(DateTime.now());
  int _navYear = DateTime.now().year;
  int _navMonth = DateTime.now().month;
  RealtimeChannel? _shiftsChannel;
  Timer? _liveTimer;

  // Helper: lấy thứ 2 của tuần chứa ngày d
  static DateTime _mondayOf(DateTime d) {
    final m = d.subtract(Duration(days: d.weekday - 1));
    return DateTime(m.year, m.month, m.day);
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _weekStart = _mondayOf(now);
    _navYear = now.year;
    _navMonth = now.month;
    WidgetsBinding.instance.addPostFrameCallback((_) => _subscribeRealtime());
    _liveTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) setState(() {});
    });
  }

  void _subscribeRealtime() {
    final s = ref.read(sessionProvider);
    if (s?.storeId == null) return;
    _shiftsChannel = Supabase.instance.client
        .channel('mgr_shifts_${s!.storeId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'staff_shifts',
          callback: (_) {
            if (mounted) {
              ref.invalidate(_myShiftsProvider);
              ref.invalidate(openShiftCCProvider);
              ref.invalidate(_realtimeEarningsProvider);
            }
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _shiftsChannel?.unsubscribe();
    super.dispose();
  }

  // ── Mở date picker để chọn tuần ──
  Future<void> _pickWeek(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _weekStart,
      firstDate: DateTime(now.year - 1),
      lastDate: now,
      helpText: 'Chọn ngày trong tuần muốn xem',
      builder: (ctx, child) => Theme(
        data: Theme.of(
          ctx,
        ).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _weekStart = _mondayOf(picked));
    }
  }

  // ── Mở date picker để chọn tháng ──
  Future<void> _pickMonth(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_navYear, _navMonth),
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tháng muốn xem',
      builder: (ctx, child) => Theme(
        data: Theme.of(
          ctx,
        ).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _navYear = picked.year;
        _navMonth = picked.month;
      });
    }
  }

  List<ShiftRecord> _applyFilter(List<ShiftRecord> all) {
    final now = DateTime.now();
    return all.where((s) {
      final ci = s.clockIn.toLocal();
      switch (_filterIdx) {
        case 0: // Hôm nay — cố định
          return ci.year == now.year &&
              ci.month == now.month &&
              ci.day == now.day;
        case 1: // Tuần đã chọn
          final weekEnd = _weekStart.add(const Duration(days: 7));
          return !ci.isBefore(_weekStart) && ci.isBefore(weekEnd);
        case 2: // Tháng đã chọn
          return ci.year == _navYear && ci.month == _navMonth;
        default:
          return true;
      }
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final shiftsAsync = ref.watch(_myShiftsProvider);
    return shiftsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.only(top: 60),
        child: Center(child: CircularProgressIndicator(color: _kNavy)),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Column(
          children: [
            const Icon(Icons.error_outline_rounded, color: _kRed, size: 40),
            const SizedBox(height: 8),
            Text(
              'Lỗi tải dữ liệu:\n$e',
              textAlign: TextAlign.center,
              style: const TextStyle(color: _kMuted, fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: () => ref.invalidate(_myShiftsProvider),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Thử lại'),
            ),
          ],
        ),
      ),
      data: (all) {
        final salaryConfigs =
            ref.watch(_storeSalaryConfigsProvider).value ??
            const <String, StaffSalaryConfig>{};
        final session = ref.watch(sessionProvider);
        final filtered = _applyFilter(all);
        // active = đang làm trong toàn bộ ca (không filter ngày)
        final activeAll = all.where((s) => s.isOpen).toList();
        final done = filtered.where((s) => !s.isOpen).toList();
        // Group done by employee
        final Map<String, List<ShiftRecord>> grouped = {};
        for (final s in done) {
          grouped.putIfAbsent(s.userName, () => []).add(s);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Nút thêm ca bù + làm mới
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (session?.storeId != null)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final created = await showCreateManualShiftSheet(
                        context: context,
                        storeId: session!.storeId!,
                        actorName: session.displayName,
                      );
                      if (created && context.mounted) {
                        ref.invalidate(_myShiftsProvider);
                        ref.invalidate(openShiftCCProvider);
                        ref.invalidate(_realtimeEarningsProvider);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('✅ Đã tạo ca bù & lưu nhật ký minh bạch'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.add_task_rounded, size: 15),
                    label: const Text(
                      'Thêm ca bù',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kNavy,
                      side: BorderSide(color: _kNavy.withValues(alpha: 0.3)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      minimumSize: const Size(0, 34),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                const SizedBox(width: 6),
                TextButton.icon(
                  onPressed: () {
                    ref.invalidate(_myShiftsProvider);
                    ref.invalidate(_storeSalaryConfigsProvider);
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Làm mới', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(foregroundColor: _kNavy),
                ),
              ],
            ),
            // Stats
            _ManagerStatsRow(
              allShifts: all,
              filtered: filtered,
              filterIdx: _filterIdx,
              salaryConfigs: salaryConfigs,
            ),
            const SizedBox(height: 16),
            // Tab Hôm nay / Tuần / Tháng
            _MgrFilterBar(
              selected: _filterIdx,
              onChanged: (i) => setState(() => _filterIdx = i),
            ),
            // Nav ← → (chỉ hiện khi Tuần hoặc Tháng)
            if (_filterIdx == 1) ...[
              const SizedBox(height: 8),
              _WeekNavBar(
                weekStart: _weekStart,
                canGoNext: _weekStart
                    .add(const Duration(days: 7))
                    .isBefore(DateTime.now().add(const Duration(days: 1))),
                onPrev: () => setState(
                  () =>
                      _weekStart = _weekStart.subtract(const Duration(days: 7)),
                ),
                onNext: () => setState(
                  () => _weekStart = _weekStart.add(const Duration(days: 7)),
                ),
                onPick: () => _pickWeek(context),
              ),
            ],
            if (_filterIdx == 2) ...[
              const SizedBox(height: 8),
              _MonthNavBar(
                year: _navYear,
                month: _navMonth,
                canGoNext:
                    !(_navYear == DateTime.now().year &&
                        _navMonth == DateTime.now().month),
                onPrev: () => setState(() {
                  if (_navMonth == 1) {
                    _navYear--;
                    _navMonth = 12;
                  } else {
                    _navMonth--;
                  }
                }),
                onNext: () => setState(() {
                  if (_navMonth == 12) {
                    _navYear++;
                    _navMonth = 1;
                  } else {
                    _navMonth++;
                  }
                }),
                onPick: () => _pickMonth(context),
              ),
            ],
            const SizedBox(height: 16),
            // ── Đang làm ──
            if (activeAll.isNotEmpty) ...[
              _MgrSectionHeader(
                icon: Icons.radio_button_checked_rounded,
                color: _kGreen,
                title: 'Đang làm ca',
                count: '${activeAll.length} người',
              ),
              const SizedBox(height: 8),
              ...activeAll.map((s) => _ShiftRow(shift: s, showName: true)),
              const SizedBox(height: 20),
            ],
            // ── Lịch sử theo nhân viên ──
            _MgrSectionHeader(
              icon: Icons.history_rounded,
              color: _kNavy,
              title: 'Lịch sử ca',
              count: '${done.length} ca',
            ),
            const SizedBox(height: 8),
            if (done.isEmpty)
              _EmptyShifts(
                message: _filterIdx == 0
                    ? 'Chưa có ca nào hôm nay'
                    : _filterIdx == 1
                    ? 'Không có ca trong tuần này'
                    : 'Không có ca trong tháng này',
              )
            else
              ...grouped.entries.map(
                (e) => _EmployeeGroup(
                  name: e.key,
                  shifts: e.value,
                  salaryConfig: e.value.isNotEmpty
                      ? salaryConfigs[e.value.first.userId]
                      : null,
                ),
              ),
          ],
        );
      },
    );
  }
}

// ── Manager filter bar ────────────────────────────────────────────────────────
class _MgrFilterBar extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onChanged;
  const _MgrFilterBar({required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    const labels = ['Hôm nay', 'Tuần này', 'Tháng này'];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 8),
        ],
      ),
      child: Row(
        children: List.generate(labels.length, (i) {
          final isOn = selected == i;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  color: isOn ? _kNavy : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  labels[i],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isOn ? Colors.white : _kMuted,
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

// ── Week nav bar ← Tuần XX · dd/mm–dd/mm → ──────────────────────────────────
class _WeekNavBar extends StatelessWidget {
  final DateTime weekStart;
  final bool canGoNext;
  final VoidCallback onPrev, onNext, onPick;
  const _WeekNavBar({
    required this.weekStart,
    required this.canGoNext,
    required this.onPrev,
    required this.onNext,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final weekEnd = weekStart.add(const Duration(days: 6));
    final weekNum = _isoWeek(weekStart);
    final startStr = DateFormat('dd/MM').format(weekStart);
    final endStr = DateFormat('dd/MM').format(weekEnd);
    final label = 'Tuần $weekNum · $startStr–$endStr';
    return _NavBar(
      label: label,
      canGoNext: canGoNext,
      onPrev: onPrev,
      onNext: onNext,
      onPick: onPick,
    );
  }

  static int _isoWeek(DateTime d) {
    final dayOfYear = int.parse(DateFormat('D').format(d));
    return ((dayOfYear - d.weekday + 10) / 7).floor();
  }
}

// ── Month nav bar ← Tháng X/YYYY → ──────────────────────────────────────────
class _MonthNavBar extends StatelessWidget {
  final int year, month;
  final bool canGoNext;
  final VoidCallback onPrev, onNext, onPick;
  const _MonthNavBar({
    required this.year,
    required this.month,
    required this.canGoNext,
    required this.onPrev,
    required this.onNext,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final label = 'Tháng $month / $year';
    return _NavBar(
      label: label,
      canGoNext: canGoNext,
      onPrev: onPrev,
      onNext: onNext,
      onPick: onPick,
    );
  }
}

// ── Shared nav bar UI — animated slide khi đổi label ─────────────────────────
class _NavBar extends StatefulWidget {
  final String label;
  final bool canGoNext;
  final VoidCallback onPrev, onNext, onPick;
  const _NavBar({
    required this.label,
    required this.canGoNext,
    required this.onPrev,
    required this.onNext,
    required this.onPick,
  });

  @override
  State<_NavBar> createState() => _NavBarState();
}

class _NavBarState extends State<_NavBar> {
  // +1 = đang đi tới (next), -1 = đang đi lui (prev)
  int _slideDir = 1;
  String _prevLabel = '';

  @override
  void didUpdateWidget(_NavBar old) {
    super.didUpdateWidget(old);
    if (old.label != widget.label) {
      _prevLabel = old.label;
      // Không cần setState vì AnimatedSwitcher tự trigger khi key đổi
    }
  }

  void _onPrev() {
    HapticFeedback.lightImpact();
    setState(() => _slideDir = -1);
    widget.onPrev();
  }

  void _onNext() {
    HapticFeedback.lightImpact();
    setState(() => _slideDir = 1);
    widget.onNext();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            _kNavy.withValues(alpha: 0.06),
            _kNavy.withValues(alpha: 0.04),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kNavy.withValues(alpha: 0.10), width: 1),
      ),
      child: Row(
        children: [
          // ── Nút Trước ──
          _NavBtn(icon: Icons.chevron_left_rounded, onTap: _onPrev),
          // ── Label với hiệu ứng slide ──
          Expanded(
            child: GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                widget.onPick();
              },
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  final offset =
                      Tween<Offset>(
                        begin: Offset(_slideDir * 0.35, 0),
                        end: Offset.zero,
                      ).animate(
                        CurvedAnimation(
                          parent: animation,
                          curve: Curves.easeOutCubic,
                        ),
                      );
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(position: offset, child: child),
                  );
                },
                child: Container(
                  key: ValueKey(widget.label),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.label,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: _kNavy,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: _kNavy.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Icon(
                          Icons.calendar_month_rounded,
                          size: 11,
                          color: _kNavy,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // ── Nút Tiếp ──
          _NavBtn(
            icon: Icons.chevron_right_rounded,
            onTap: widget.canGoNext ? _onNext : null,
          ),
        ],
      ),
    );
  }
}

class _NavBtn extends StatefulWidget {
  final IconData icon;
  final VoidCallback? onTap;
  const _NavBtn({required this.icon, required this.onTap});
  @override
  State<_NavBtn> createState() => _NavBtnState();
}

class _NavBtnState extends State<_NavBtn> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 120),
    );
    _scale = Tween<double>(
      begin: 1.0,
      end: 0.82,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _tap() {
    if (widget.onTap == null) return;
    _ctrl.forward().then((_) => _ctrl.reverse());
    widget.onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.onTap != null;
    return GestureDetector(
      onTap: _tap,
      child: AnimatedBuilder(
        animation: _scale,
        builder: (_, child) =>
            Transform.scale(scale: _scale.value, child: child),
        child: Container(
          width: 40,
          height: 40,
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: _kNavy.withValues(alpha: 0.10),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Icon(
            widget.icon,
            size: 20,
            color: active ? _kNavy : _kMuted.withValues(alpha: 0.3),
          ),
        ),
      ),
    );
  }
}

// ── Section header ────────────────────────────────────────────────────────────
class _MgrSectionHeader extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title, count;
  const _MgrSectionHeader({
    required this.icon,
    required this.color,
    required this.title,
    required this.count,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 15, color: color),
      ),
      const SizedBox(width: 8),
      Text(
        title,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
      const Spacer(),
      Text(count, style: const TextStyle(fontSize: 12, color: _kMuted)),
    ],
  );
}

// ── Employee group (collapsible) ──────────────────────────────────────────────
class _EmployeeGroup extends StatefulWidget {
  final String name;
  final List<ShiftRecord> shifts;
  final StaffSalaryConfig? salaryConfig;
  const _EmployeeGroup({
    required this.name,
    required this.shifts,
    this.salaryConfig,
  });
  @override
  State<_EmployeeGroup> createState() => _EmployeeGroupState();
}

class _EmployeeGroupState extends State<_EmployeeGroup> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    // Không cộng giờ vô hạn của ca đang mở quá 14 tiếng (treo quên chốt)
    final totalMin = widget.shifts
        .where((r) => !r.isStaleOpen)
        .fold<int>(0, (s, r) => s + r.billableMinutes);
    final totalStr = totalMin >= 60
        ? '${totalMin ~/ 60}h${(totalMin % 60).toString().padLeft(2, '0')}'
        : '${totalMin}p';
    final caCount = widget.shifts.length;
    final totalAdjMin = widget.shifts.fold<int>(
      0,
      (s, r) => s + r.timeAdjustmentMinutes,
    );
    final double? totalPay = widget.salaryConfig == null
        ? null
        : widget.shifts.fold<double>(
            0.0,
            (sum, s) =>
                sum +
                TinhLuongRepository.calculateSingleShiftEarnings(
                  shift: s,
                  config: widget.salaryConfig,
                  includeRunningShift: true,
                ).netPay,
          );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 8),
        ],
      ),
      child: Column(
        children: [
          // Header row
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  // Avatar
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _kNavy.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Center(
                      child: Text(
                        widget.name.isNotEmpty
                            ? widget.name[0].toUpperCase()
                            : '?',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: _kNavy,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Name + summary
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                            color: _kNavy,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$caCount ca · $totalStr làm việc'
                          '${totalAdjMin != 0 ? " (${ShiftRecord.formatMinutesDelta(totalAdjMin)} QL)" : ""}',
                          style: const TextStyle(fontSize: 12, color: _kMuted),
                        ),
                      ],
                    ),
                  ),
                  if (totalPay != null) ...[
                    Text(
                      fmtVnd(totalPay),
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13.5,
                        color: _kGreen,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  // Arrow
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: _kMuted,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Expandable shifts
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Column(
              children: [
                Divider(height: 1, color: const Color(0xFFE5E7EB)),
                ...widget.shifts.map((s) => _ShiftRowCompact(shift: s)),
              ],
            ),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 220),
          ),
        ],
      ),
    );
  }
}

// ── Compact shift row (inside group) ─────────────────────────────────────────
class _ShiftRowCompact extends ConsumerWidget {
  final ShiftRecord shift;
  const _ShiftRowCompact({required this.shift});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final isManager =
        session != null &&
        StaffService.isAttendanceManagerRole(
          isOwner: session.isOwner,
          role: session.role,
        );
    final salaryCfg = ref
        .watch(_storeSalaryConfigsProvider)
        .value?[shift.userId];
    final shiftPay = salaryCfg != null
        ? TinhLuongRepository.calculateSingleShiftEarnings(
            shift: shift,
            config: salaryCfg,
            includeRunningShift: true,
          ).netPay
        : null;

    final ci = DateFormat('HH:mm').format(shift.clockIn.toLocal());
    final co = shift.clockOut != null
        ? DateFormat('HH:mm').format(shift.clockOut!.toLocal())
        : 'Đang làm';
    final date = DateFormat('dd/MM').format(shift.clockIn.toLocal());

    return InkWell(
      onTap: () => _showPhotoAuditDialog(context, ref, shift, isManager),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Row(
          children: [
            // Photo thumbnail
            if (shift.photoUrl != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(
                  shift.photoUrl!,
                  width: 36,
                  height: 36,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => _smallAvatar(),
                ),
              )
            else
              _smallAvatar(),
            const SizedBox(width: 10),
            // Time
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        date,
                        style: const TextStyle(fontSize: 10, color: _kMuted),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: (shift.isOpen ? _kGreen : _kNavy).withValues(
                            alpha: 0.08,
                          ),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          '$ci → $co',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: shift.isOpen ? _kGreen : _kNavy,
                          ),
                        ),
                      ),
                      if (shift.isOpen)
                        Container(
                          margin: const EdgeInsets.only(left: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: _kGreen,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            'LIVE',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 8,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      _buildLocationBadge(ref),
                      if (shift.timeAdjustmentMinutes != 0)
                        Container(
                          margin: const EdgeInsets.only(left: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color:
                                (shift.timeAdjustmentMinutes > 0
                                        ? _kGreen
                                        : _kRed)
                                    .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '🛠️ ${shift.adjustmentMinutesLabel}',
                            style: TextStyle(
                              color: shift.timeAdjustmentMinutes > 0
                                  ? _kGreen
                                  : _kRed,
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (shift.lastAdjustmentReason != null &&
                      shift.lastAdjustmentReason!.trim().isNotEmpty)
                    Text(
                      'Điều chỉnh (${shift.lastAdjustedByName ?? "QL"}): ${shift.lastAdjustmentReason!.trim()}',
                      style: const TextStyle(
                        fontSize: 10,
                        color: Color(0xFF0284C7),
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  else if (shift.address != null)
                    Text(
                      shift.address!,
                      style: const TextStyle(fontSize: 10, color: _kMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            // Duration + estimated pay
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  shift.billableDurationStr,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: shift.isOpen ? _kGreen : _kNavy,
                    fontSize: 13,
                  ),
                ),
                if (shiftPay != null)
                  Text(
                    fmtVnd(shiftPay),
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: _kGreen,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationBadge(WidgetRef ref) {
    final locAsync = ref.watch(_storeLocationProvider);
    return locAsync.maybeWhen(
      data: (config) {
        final storeLat = config['lat'] as double?;
        final storeLng = config['lng'] as double?;
        final storeRadius = config['radius'] as double? ?? 200.0;

        if (storeLat == null ||
            storeLng == null ||
            !storeLat.isFinite ||
            !storeLng.isFinite) {
          return const SizedBox.shrink();
        }

        if (shift.latitude == null ||
            shift.longitude == null ||
            !shift.latitude!.isFinite ||
            !shift.longitude!.isFinite) {
          return Container(
            margin: const EdgeInsets.only(left: 4),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: Colors.grey.shade400,
              borderRadius: BorderRadius.circular(4),
            ),
            child: const Text(
              '⚠️ Không GPS',
              style: TextStyle(
                color: Colors.white,
                fontSize: 8,
                fontWeight: FontWeight.w800,
              ),
            ),
          );
        }

        final distance = Geolocator.distanceBetween(
          shift.latitude!,
          shift.longitude!,
          storeLat,
          storeLng,
        );

        if (!distance.isFinite) {
          return const SizedBox.shrink();
        }

        final isOut = distance > storeRadius;
        final meters = distance.round();
        return Container(
          margin: const EdgeInsets.only(left: 4),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: isOut
                ? _kRed.withValues(alpha: 0.1)
                : _kGreen.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: isOut ? _kRed : _kGreen, width: 0.5),
          ),
          child: Text(
            isOut ? '⚠️ Lệch ${meters}m' : '✓ Ở quán',
            style: TextStyle(
              color: isOut ? _kRed : _kGreen,
              fontSize: 8,
              fontWeight: FontWeight.w800,
            ),
          ),
        );
      },
      orElse: () => const SizedBox.shrink(),
    );
  }

  Widget _smallAvatar() => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: _kNavy.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(8),
    ),
    child: const Icon(Icons.person_rounded, color: _kNavy, size: 18),
  );
}

// ── Circular pulse button ─────────────────────────────────────────────────────
class _ClockButton extends StatelessWidget {
  final bool isClockedIn, loading;
  final Duration elapsed;
  final Animation<double> pulseAnim;
  final VoidCallback onTap;
  const _ClockButton({
    required this.isClockedIn,
    required this.elapsed,
    required this.pulseAnim,
    required this.loading,
    required this.onTap,
  });

  String _fmtElapsed(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    if (h > 0)
      return '${h}h ${m.toString().padLeft(2, '0')}m ${s.toString().padLeft(2, '0')}s';
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final color = isClockedIn ? _kRed : _kGreen;
    final label = isClockedIn ? 'RA CA' : 'VÀO CA';
    final icon = isClockedIn ? Icons.logout_rounded : Icons.login_rounded;

    return Column(
      children: [
        // Pulse ring + button
        GestureDetector(
          onTap: loading ? null : onTap,
          child: AnimatedBuilder(
            animation: pulseAnim,
            builder: (_, child) =>
                Transform.scale(scale: pulseAnim.value, child: child),
            child: Container(
              width: 160,
              height: 160,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: 0.35),
                    blurRadius: 32,
                    spreadRadius: 8,
                  ),
                  BoxShadow(
                    color: color.withValues(alpha: 0.15),
                    blurRadius: 60,
                    spreadRadius: 20,
                  ),
                ],
              ),
              child: loading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 3,
                      ),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon, color: Colors.white, size: 36),
                        const SizedBox(height: 6),
                        Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        // Sub-label
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: isClockedIn
              ? Column(
                  key: const ValueKey('in'),
                  children: [
                    Text(
                      _fmtElapsed(elapsed),
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: _kNavy,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Thời gian đang làm',
                      style: TextStyle(fontSize: 12, color: _kMuted),
                    ),
                  ],
                )
              : Column(
                  key: const ValueKey('out'),
                  children: [
                    const Text(
                      'Chưa vào ca',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: _kNavy,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Nhấn để bắt đầu ca làm việc',
                      style: TextStyle(fontSize: 12, color: _kMuted),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

// ── Stats row (employee) ──────────────────────────────────────────────────────
class _StatsRow extends StatelessWidget {
  final List<ShiftRecord> shifts;
  final Map<String, dynamic>? openShift;
  const _StatsRow({required this.shifts, required this.openShift});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final todayShifts = shifts
        .where(
          (s) =>
              s.clockIn.year == now.year &&
              s.clockIn.month == now.month &&
              s.clockIn.day == now.day,
        )
        .toList();
    // ‼️ FIX: truncate weekStart về 00:00:00 để không loại ca vào thứ 2 sáng sớm
    final nowMon = now.subtract(Duration(days: now.weekday - 1));
    final weekStart = DateTime(
      nowMon.year,
      nowMon.month,
      nowMon.day,
    ); // midnight
    final weekMin = shifts
        .where((s) => !s.isStaleOpen && !s.clockIn.isBefore(weekStart))
        .fold<int>(0, (sum, s) => sum + s.billableMinutes);
    final todayMin = todayShifts
        .where((s) => !s.isStaleOpen)
        .fold<int>(0, (sum, s) => sum + s.billableMinutes);

    return Row(
      children: [
        _StatChip(
          'Ca hôm nay',
          '${todayShifts.length}',
          Icons.today_rounded,
          _kNavy,
        ),
        const SizedBox(width: 10),
        _StatChip(
          'Giờ hôm nay',
          '${todayMin ~/ 60}h${(todayMin % 60).toString().padLeft(2, '0')}',
          Icons.timer_rounded,
          _kOrange,
        ),
        const SizedBox(width: 10),
        _StatChip(
          'Giờ tuần',
          '${weekMin ~/ 60}h${(weekMin % 60).toString().padLeft(2, '0')}',
          Icons.date_range_rounded,
          _kGreen,
        ),
      ],
    );
  }
}

Widget _StatChip(String label, String value, IconData icon, Color color) =>
    Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.15)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
            ),
          ],
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(height: 5),
            Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 16,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              label,
              style: const TextStyle(
                color: _kMuted,
                fontSize: 9,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );

// ── Manager stats ─────────────────────────────────────────────────────────────
class _ManagerStatsRow extends StatelessWidget {
  final List<ShiftRecord> allShifts; // toàn bộ ca — để tính 'Đang làm'
  final List<ShiftRecord> filtered; // ca đã filter theo period
  final int filterIdx; // 0=hôm nay, 1=tuần, 2=tháng
  final Map<String, StaffSalaryConfig> salaryConfigs;
  const _ManagerStatsRow({
    required this.allShifts,
    required this.filtered,
    required this.filterIdx,
    this.salaryConfigs = const {},
  });

  @override
  Widget build(BuildContext context) {
    // Đang làm: luôn lấy từ tất cả ca (không bị filter ngày)
    final active = allShifts.where((s) => s.isOpen).length;
    // Tính tổng giờ công thực tế (gồm cả phút cộng/trừ và ca đang mở <14h)
    int totalMin = 0;
    double estPay = 0;
    bool hasRunningPay = false;
    for (final s in filtered) {
      if (s.isStaleOpen) continue;
      totalMin += s.billableMinutes;
      if (salaryConfigs.isNotEmpty) {
        final cfg = salaryConfigs[s.userId];
        if (cfg != null) {
          final calc = TinhLuongRepository.calculateSingleShiftEarnings(
            shift: s,
            config: cfg,
            includeRunningShift: true,
          );
          estPay += calc.netPay;
          if (calc.isRunningEstimate && calc.netPay > 0) hasRunningPay = true;
        }
      }
    }
    final periodLabels = ['Ca hôm nay', 'Ca tuần', 'Ca tháng'];
    final label = periodLabels[filterIdx];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1C2151), Color(0xFF2D3180)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            children: [
              _MgrStat('$active', 'Đang làm', Icons.people_rounded, Colors.white),
              _divider(),
              _MgrStat(
                '${filtered.length}',
                label,
                Icons.today_rounded,
                Colors.white,
              ),
              _divider(),
              _MgrStat(
                '${totalMin ~/ 60}h${(totalMin % 60).toString().padLeft(2, '0')}',
                'Tổng giờ',
                Icons.timer_rounded,
                Colors.white,
              ),
            ],
          ),
          if (salaryConfigs.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.payments_rounded,
                    color: Color(0xFF4ADE80),
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      filterIdx == 0
                          ? 'Tiền công tạm tính hôm nay${hasRunningPay ? " (gồm ca đang chạy)" : ""}'
                          : 'Tiền công tạm tính kỳ chọn',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    fmtVnd(estPay),
                    style: const TextStyle(
                      color: Color(0xFF4ADE80),
                      fontSize: 14.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _divider() => Container(
    width: 1,
    height: 36,
    color: Colors.white.withValues(alpha: 0.2),
    margin: const EdgeInsets.symmetric(horizontal: 12),
  );
}

Widget _MgrStat(String value, String label, IconData icon, Color color) =>
    Expanded(
      child: Column(
        children: [
          Icon(icon, color: color.withValues(alpha: 0.8), size: 16),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            label,
            style: TextStyle(color: color.withValues(alpha: 0.7), fontSize: 9),
          ),
        ],
      ),
    );

// ── Shift history row ─────────────────────────────────────────────────────────
class _ShiftRow extends ConsumerWidget {
  final ShiftRecord shift;
  final bool showName;
  const _ShiftRow({required this.shift, this.showName = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final isManager =
        session != null &&
        StaffService.isAttendanceManagerRole(
          isOwner: session.isOwner,
          role: session.role,
        );
    final salaryConfigs = isManager
        ? ref.watch(_storeSalaryConfigsProvider).value
        : null;
    final salaryCfg = salaryConfigs?[shift.userId];
    final shiftPay = salaryCfg != null
        ? TinhLuongRepository.calculateSingleShiftEarnings(
            shift: shift,
            config: salaryCfg,
            includeRunningShift: true,
          ).netPay
        : null;

    final clockIn = DateFormat('HH:mm').format(shift.clockIn.toLocal());
    final clockOut = shift.clockOut != null
        ? DateFormat('HH:mm').format(shift.clockOut!.toLocal())
        : null;
    final date = DateFormat('dd/MM').format(shift.clockIn.toLocal());
    final isOpen = shift.isOpen;
    final borderColor = isOpen ? _kGreen : const Color(0xFFE5E7EB);

    return InkWell(
      onTap: () => _showPhotoAuditDialog(context, ref, shift, isManager),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: IntrinsicHeight(
            child: Row(
              children: [
                // Left accent
                Container(
                  width: 4,
                  color: isOpen ? _kGreen : const Color(0xFFE5E7EB),
                ),
                // Photo
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: shift.photoUrl != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.network(
                            shift.photoUrl!,
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const _AvatarPh(),
                          ),
                        )
                      : const _AvatarPh(),
                ),
                // Info
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showName)
                          Text(
                            shift.userName.trim().isNotEmpty
                                ? shift.userName
                                : 'Nhân viên',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: _kNavy,
                            ),
                          ),
                        Row(
                          children: [
                            Text(
                              date,
                              style: const TextStyle(
                                fontSize: 11,
                                color: _kMuted,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: (isOpen ? _kGreen : _kNavy).withValues(
                                  alpha: 0.08,
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                isOpen
                                    ? '$clockIn → Đang làm'
                                    : '$clockIn → ${clockOut ?? ''}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isOpen ? _kGreen : _kNavy,
                                ),
                              ),
                            ),
                            if (isOpen)
                              Container(
                                margin: const EdgeInsets.only(left: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: _kGreen,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: const Text(
                                  'LIVE',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            _buildLocationBadge(ref),
                          ],
                        ),
                        if (shift.address != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            shift.address!,
                            style: const TextStyle(
                              fontSize: 10,
                              color: _kMuted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        if (shift.checkIsForgotClockout) ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _kRed.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: _kRed.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Text(
                              shift.isAutoClosed
                                  ? '🤖 Hệ thống tự cắt ca · Quên ra ca (trừ 50% chờ QL xác nhận)'
                                  : '🔴 Quên chốt ca (>14h) - Trừ 50% lương',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: _kRed,
                              ),
                            ),
                          ),
                        ],
                        if (shift.timeAdjustmentMinutes != 0) ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  (shift.timeAdjustmentMinutes > 0
                                          ? _kGreen
                                          : _kRed)
                                      .withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color:
                                    (shift.timeAdjustmentMinutes > 0
                                            ? _kGreen
                                            : _kRed)
                                        .withValues(alpha: 0.3),
                              ),
                            ),
                            child: Text(
                              '🛠️ ${shift.timeAdjustmentMinutes > 0 ? "Cộng" : "Trừ"} ${shift.adjustmentMinutesLabel}'
                              ' (${shift.lastAdjustedByName ?? shift.overrideBy ?? "Quản lý"})'
                              '${(shift.lastAdjustmentReason ?? shift.overrideReason)?.trim().isNotEmpty == true ? ": ${(shift.lastAdjustmentReason ?? shift.overrideReason)!.trim()}" : ""}',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: shift.timeAdjustmentMinutes > 0
                                    ? _kGreen
                                    : _kRed,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        if (shift.isManagerOverridden &&
                            shift.timeAdjustmentMinutes == 0) ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF0284C7,
                              ).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '🛡️ Điều chỉnh bởi ${shift.overrideBy ?? "Quản lý"}: ${shift.overrideReason ?? "Khôi phục lương"}',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0284C7),
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        if (shiftHasOvertime(
                                    shift,
                                    ref
                                            .watch(_otThresholdProvider(
                                                shift.userId))
                                            .value ??
                                        8.0)) ...[
                          const SizedBox(height: 4),
                          if (shift.isOtApproved)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _kGreen.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '🟢 OT đã duyệt (${shift.otApprovedBy ?? "Quản lý"}): ${shift.otReason ?? "Tăng ca"}',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: _kGreen,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            )
                          else
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _kOrange.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                '🟡 Chờ Quản lý duyệt OT',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: _kOrange,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                // Duration + live pay (cho Quản lý/Chủ quán)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        shift.billableDurationStr,
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: isOpen ? _kGreen : _kNavy,
                          fontSize: 15,
                        ),
                      ),
                      if (shiftPay != null)
                        Text(
                          isOpen ? '~${fmtVnd(shiftPay)}' : fmtVnd(shiftPay),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _kGreen,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLocationBadge(WidgetRef ref) {
    final locAsync = ref.watch(_storeLocationProvider);
    return locAsync.maybeWhen(
      data: (config) {
        final storeLat = config['lat'] as double?;
        final storeLng = config['lng'] as double?;
        final storeRadius = config['radius'] as double? ?? 200.0;

        if (storeLat == null ||
            storeLng == null ||
            !storeLat.isFinite ||
            !storeLng.isFinite) {
          return const SizedBox.shrink();
        }

        if (shift.latitude == null ||
            shift.longitude == null ||
            !shift.latitude!.isFinite ||
            !shift.longitude!.isFinite) {
          return Container(
            margin: const EdgeInsets.only(left: 6),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
            decoration: BoxDecoration(
              color: Colors.grey.shade400,
              borderRadius: BorderRadius.circular(4),
            ),
            child: const Text(
              '⚠️ Không GPS',
              style: TextStyle(
                color: Colors.white,
                fontSize: 8,
                fontWeight: FontWeight.w800,
              ),
            ),
          );
        }

        final distance = Geolocator.distanceBetween(
          shift.latitude!,
          shift.longitude!,
          storeLat,
          storeLng,
        );

        if (!distance.isFinite) {
          return const SizedBox.shrink();
        }

        final isOut = distance > storeRadius;
        final meters = distance.round();
        return Container(
          margin: const EdgeInsets.only(left: 6),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
          decoration: BoxDecoration(
            color: isOut
                ? _kRed.withValues(alpha: 0.1)
                : _kGreen.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: isOut ? _kRed : _kGreen, width: 0.5),
          ),
          child: Text(
            isOut ? '⚠️ Lệch ${meters}m' : '✓ Ở quán',
            style: TextStyle(
              color: isOut ? _kRed : _kGreen,
              fontSize: 8,
              fontWeight: FontWeight.w800,
            ),
          ),
        );
      },
      orElse: () => const SizedBox.shrink(),
    );
  }
}

class _AvatarPh extends StatelessWidget {
  const _AvatarPh();
  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(
      color: _kNavy.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(10),
    ),
    child: const Icon(Icons.person_rounded, color: _kNavy, size: 22),
  );
}

class _ClockSkeleton extends StatelessWidget {
  const _ClockSkeleton();
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Container(
        width: 160,
        height: 160,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.grey.shade200,
        ),
      ),
      const SizedBox(height: 12),
      Container(
        width: 100,
        height: 14,
        decoration: BoxDecoration(
          color: Colors.grey.shade200,
          borderRadius: BorderRadius.circular(7),
        ),
      ),
    ],
  );
}

class _EmptyShifts extends StatelessWidget {
  final String? message;
  const _EmptyShifts({this.message});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(32),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.fingerprint_rounded, size: 52, color: Colors.grey.shade300),
        const SizedBox(height: 12),
        Text(
          message ?? 'Chưa có ca nào',
          style: const TextStyle(
            color: _kMuted,
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Nhấn nút để bắt đầu ca làm việc đầu tiên',
          style: TextStyle(color: _kMuted, fontSize: 11),
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// TABLET RIGHT PANEL — Chamcong Stats Sidebar
// ─────────────────────────────────────────────────────────────────────────────
class _ChamCongRightPanel extends StatelessWidget {
  final AsyncValue<List<ShiftRecord>> shiftsAsync;
  const _ChamCongRightPanel({required this.shiftsAsync});

  @override
  Widget build(BuildContext context) {
    final shifts = shiftsAsync.value ?? [];
    final now = DateTime.now();
    final todayShifts = shifts.where((s) {
      final ci = s.clockIn.toLocal();
      return ci.year == now.year && ci.month == now.month && ci.day == now.day;
    }).toList();
    final activeCount = shifts.where((s) => s.isOpen).length;
    final totalHours = shifts.where((s) => !s.isStaleOpen).fold<double>(0, (
      sum,
      s,
    ) {
      return sum + s.billableMinutes / 60;
    });

    return Container(
      color: const Color(0xFFF5F0EA),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 80),
        children: [
          _CCCard(
            title: 'Tổng quan',
            icon: Icons.fingerprint_rounded,
            child: Column(
              children: [
                _CCRow(
                  label: 'Tổng ca',
                  value: '${shifts.length}',
                  color: _kNavy,
                ),
                const Divider(height: 1),
                _CCRow(
                  label: 'Đang làm',
                  value: '$activeCount',
                  color: _kGreen,
                ),
                const Divider(height: 1),
                _CCRow(
                  label: 'Hôm nay',
                  value: '${todayShifts.length} ca',
                  color: _kOrange,
                ),
                const Divider(height: 1),
                _CCRow(
                  label: 'Tổng giờ',
                  value: '${totalHours.toStringAsFixed(1)}h',
                  color: _kNavy,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CCCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;
  const _CCCard({required this.title, required this.icon, required this.child});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [
        BoxShadow(
          color: _kNavy.withValues(alpha: 0.07),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Row(
            children: [
              Icon(icon, size: 16, color: _kNavy),
              const SizedBox(width: 6),
              Text(
                title,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: _kNavy,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(padding: const EdgeInsets.all(14), child: child),
      ],
    ),
  );
}

class _CCRow extends StatelessWidget {
  final String label, value;
  final Color color;
  const _CCRow({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.plusJakartaSans(fontSize: 13, color: _kNavy),
          ),
        ),
        Text(
          value,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    ),
  );
}

Future<Uint8List> _addWatermarkToImage(
  Uint8List originalImageBytes,
  String dateTimeText,
  String locationText,
) async {
  try {
    final ui.Codec codec = await ui.instantiateImageCodec(originalImageBytes);
    final ui.FrameInfo frameInfo = await codec.getNextFrame();
    final ui.Image image = frameInfo.image;

    final double originalWidth = image.width.toDouble();
    final double originalHeight = image.height.toDouble();

    // Giới hạn chiều rộng tối đa 600px để giữ nét trên ảnh web & mobile
    double targetWidth = originalWidth;
    double targetHeight = originalHeight;
    if (originalWidth > 600) {
      targetWidth = 600;
      targetHeight = (originalHeight * 600) / originalWidth;
    }

    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder);

    // 1. Vẽ ảnh nền
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, originalWidth, originalHeight),
      Rect.fromLTWH(0, 0, targetWidth, targetHeight),
      Paint()..filterQuality = ui.FilterQuality.medium,
    );

    // 2. Chuẩn bị text watermark (Dùng chữ thường THỜI GIAN, VỊ TRÍ thay cho Emoji để tránh lỗi font Web canvas)
    final double fontSize = (targetWidth * 0.036).clamp(12.0, 18.0);

    final ui.ParagraphBuilder builder = ui.ParagraphBuilder(
      ui.ParagraphStyle(
        textAlign: TextAlign.left,
        fontSize: fontSize,
        maxLines: 3,
      ),
    );

    builder.pushStyle(
      ui.TextStyle(
        color: const Color(0xFFFFD700), // Màu vàng rực rỡ
        fontWeight: FontWeight.bold,
      ),
    );
    builder.addText('THOI GIAN: $dateTimeText\n');

    builder.pushStyle(
      ui.TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
    );
    builder.addText('VI TRI: $locationText');

    final ui.Paragraph paragraph = builder.build();
    paragraph.layout(ui.ParagraphConstraints(width: targetWidth - 28));

    // 3. Đóng khung đen bán trong suốt ôm trọn chữ
    final double padding = 10.0;
    final double overlayHeight = paragraph.height + (padding * 2);

    final Paint backgroundPaint = Paint()
      ..color =
          const Color(0xD9000000) // Đen 85% opacity
      ..style = PaintingStyle.fill;

    canvas.drawRect(
      Rect.fromLTWH(
        0,
        targetHeight - overlayHeight,
        targetWidth,
        overlayHeight,
      ),
      backgroundPaint,
    );

    // 4. Vẽ thanh màu cam bên trái khung watermark
    final Paint accentPaint = Paint()
      ..color = const Color(0xFFEA580C)
      ..style = PaintingStyle.fill;
    canvas.drawRect(
      Rect.fromLTWH(0, targetHeight - overlayHeight, 6, overlayHeight),
      accentPaint,
    );

    // 5. Vẽ chữ lên khung
    canvas.drawParagraph(
      paragraph,
      Offset(14, targetHeight - overlayHeight + padding),
    );

    final ui.Picture picture = recorder.endRecording();
    final ui.Image watermarkedImage = await picture.toImage(
      targetWidth.toInt(),
      targetHeight.toInt(),
    );

    final ByteData? byteData = await watermarkedImage.toByteData(
      format: ui.ImageByteFormat.png,
    );

    image.dispose();
    watermarkedImage.dispose();

    if (byteData != null) {
      return byteData.buffer.asUint8List();
    }
  } catch (e) {
    debugPrint('[ChamCong] Watermark error: $e');
  }
  return originalImageBytes;
}

// ─────────────────────────────────────────────────────────────────────────────
// DIALOG KIỂM TRA NGẪU NHIÊN ẢNH CHỤP ĐIỂM DANH LIVE CỦA NHÂN VIÊN
// ─────────────────────────────────────────────────────────────────────────────
Future<void> _showPhotoAuditDialog(
  BuildContext context,
  WidgetRef ref,
  ShiftRecord shift,
  bool isManager,
) async {
  // Ngưỡng OT của nhân viên (tải trước khi mở hộp thoại để nút "Duyệt OT" đúng ngay).
  // Chặn bấm 2 lần trong lúc đang tải → không mở 2 hộp chồng nhau.
  if (_auditDialogOpening) return;
  _auditDialogOpening = true;
  final double otThreshold;
  final StaffSalaryConfig? salaryCfg;
  final List<ShiftAdjustmentLog> adjustmentLogs;
  try {
    final storeId = ref.read(sessionProvider)?.storeId ?? '';
    final loaded = await Future.wait<dynamic>([
      StaffSalaryConfigRepo.fetchByUserId(shift.userId).catchError((_) => null),
      if (storeId.isNotEmpty)
        StaffService.getShiftAdjustments(
          storeId: storeId,
          shiftId: shift.id,
          limit: 30,
        ).catchError((_) => <ShiftAdjustmentLog>[])
      else
        Future.value(<ShiftAdjustmentLog>[]),
    ]);
    salaryCfg = loaded[0] as StaffSalaryConfig?;
    otThreshold = salaryCfg?.otThresholdHours ?? 8.0;
    adjustmentLogs = loaded[1] as List<ShiftAdjustmentLog>;
  } finally {
    _auditDialogOpening = false;
  }
  if (!context.mounted) return;
  final shiftCalc = TinhLuongRepository.calculateSingleShiftEarnings(
    shift: shift,
    config: salaryCfg,
    includeRunningShift: true,
  );
  final clockInStr = DateFormat(
    'HH:mm dd/MM/yyyy',
  ).format(shift.clockIn.toLocal());
  final clockOutStr = shift.clockOut != null
      ? DateFormat('HH:mm dd/MM/yyyy').format(shift.clockOut!.toLocal())
      : 'Đang trong ca (LIVE)';

  showDialog(
    context: context,
    builder: (ctx) => Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: 420,
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _kNavy.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.verified_user_rounded,
                      color: _kNavy,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          shift.userName.isNotEmpty
                              ? shift.userName
                              : 'Nhân viên',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: _kNavy,
                          ),
                        ),
                        Text(
                          shift.isOpen
                              ? '🟢 Đang làm việc'
                              : '⚪ Đã kết thúc ca',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: shift.isOpen ? _kGreen : _kMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Ảnh kiểm tra ngẫu nhiên
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: shift.photoUrl != null
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: AspectRatio(
                          aspectRatio: 1.35,
                          child: Image.network(
                            shift.photoUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                              color: Colors.grey.shade100,
                              child: const Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.broken_image_rounded,
                                      size: 40,
                                      color: Colors.grey,
                                    ),
                                    SizedBox(height: 8),
                                    Text(
                                      'Không tải được ảnh',
                                      style: TextStyle(
                                        color: Colors.grey,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : Container(
                        padding: const EdgeInsets.all(32),
                        color: Colors.grey.shade100,
                        child: const Column(
                          children: [
                            Icon(
                              Icons.no_photography_rounded,
                              size: 48,
                              color: Colors.grey,
                            ),
                            SizedBox(height: 10),
                            Text(
                              'Chưa có ảnh chụp selfie ca này',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: _kNavy,
                                fontSize: 13,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Ca làm việc tạo trước khi áp dụng bắt buộc chụp ảnh live',
                              style: TextStyle(color: _kMuted, fontSize: 11),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
              ),
              const SizedBox(height: 16),

              // Chi tiết ca
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: FutureBuilder<Map<String, dynamic>>(
                  future: () async {
                    final cached = ref.read(_storeLocationProvider).asData?.value;
                    if (cached != null) return cached;
                    final repo = AppSettingsRepository(ref.read(sessionProvider)?.storeId);
                    final cfg = await repo.getAttendanceConfig();
                    return <String, dynamic>{
                      'lat': cfg.lat,
                      'lng': cfg.lng,
                      'radius': cfg.radius,
                      'address': cfg.address,
                    };
                  }(),
                  builder: (context, snapshot) {
                    String locationText = 'Chấm công không có toạ độ GPS';
                    String? distanceBadge;
                    Color? badgeColor;

                    if (shift.address != null && shift.address!.isNotEmpty) {
                      locationText = shift.address!;
                    } else if (shift.latitude != null &&
                        shift.longitude != null &&
                        shift.latitude!.isFinite &&
                        shift.longitude!.isFinite) {
                      locationText =
                          '${shift.latitude!.toStringAsFixed(5)}, ${shift.longitude!.toStringAsFixed(5)}';
                    }

                    if (snapshot.hasData &&
                        shift.latitude != null &&
                        shift.longitude != null &&
                        shift.latitude!.isFinite &&
                        shift.longitude!.isFinite) {
                      final storeLat = (snapshot.data!['lat'] as num?)?.toDouble();
                      final storeLng = (snapshot.data!['lng'] as num?)?.toDouble();
                      final radius = (snapshot.data!['radius'] as num?)?.toDouble() ?? 200.0;

                      if (storeLat != null &&
                          storeLng != null &&
                          storeLat.isFinite &&
                          storeLng.isFinite) {
                        final distance = Geolocator.distanceBetween(
                          shift.latitude!,
                          shift.longitude!,
                          storeLat,
                          storeLng,
                        );
                        if (distance.isFinite) {
                          final meters = distance.round();
                          if (distance <= radius) {
                            distanceBadge =
                                '✓ Chuẩn vị trí quán (cách ${meters}m)';
                            badgeColor = _kGreen;
                          } else {
                            distanceBadge =
                                '⚠️ Lệch vị trí (cách quán ${meters}m)';
                            badgeColor = _kOrange;
                          }
                        }
                      }
                    }

                    return Column(
                      children: [
                        _auditDetailRow(
                          Icons.access_time_filled_rounded,
                          'Vào ca:',
                          clockInStr,
                        ),
                        const SizedBox(height: 8),
                        _auditDetailRow(
                          Icons.logout_rounded,
                          'Ra ca:',
                          clockOutStr,
                        ),
                        if (shift.originalClockIn != null ||
                            shift.originalClockOut != null) ...[
                          const SizedBox(height: 8),
                          _auditDetailRow(
                            Icons.history_rounded,
                            'Giờ chấm gốc:',
                            '${DateFormat('HH:mm').format((shift.originalClockIn ?? shift.clockIn).toLocal())} → '
                                '${(shift.originalClockOut ?? shift.clockOut) != null ? DateFormat('HH:mm').format((shift.originalClockOut ?? shift.clockOut)!.toLocal()) : "Chưa chốt"}',
                            valueColor: _kMuted,
                          ),
                        ],
                        if (shift.timeAdjustmentMinutes != 0) ...[
                          const SizedBox(height: 8),
                          _auditDetailRow(
                            Icons.tune_rounded,
                            'Cộng/trừ giờ:',
                            '${shift.adjustmentMinutesLabel} (Tổng tính công: ${shift.billableDurationStr})',
                            valueColor: shift.timeAdjustmentMinutes > 0
                                ? _kGreen
                                : _kRed,
                          ),
                        ],
                        if (salaryCfg != null) ...[
                          const SizedBox(height: 8),
                          _auditDetailRow(
                            Icons.payments_rounded,
                            'Tiền ca tạm tính:',
                            '${shift.isOpen ? "~" : ""}${fmtVnd(shiftCalc.netPay)} (${shiftCalc.totalHours.toStringAsFixed(1)}h)',
                            valueColor: _kGreen,
                          ),
                        ],
                        const SizedBox(height: 8),
                        _auditDetailRow(
                          Icons.location_on_rounded,
                          'Vị trí Check-in:',
                          locationText,
                        ),
                        if (distanceBadge != null) ...[
                          const SizedBox(height: 8),
                          _auditDetailRow(
                            Icons.straighten_rounded,
                            'Khoảng cách quán:',
                            distanceBadge,
                            valueColor: badgeColor,
                          ),
                        ],
                        if (shift.note.trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          _auditDetailRow(
                            Icons.notes_rounded,
                            'Ghi chú:',
                            shift.note.trim(),
                            valueColor: shift.isAutoClosed ? _kOrange : _kNavy,
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),

              // Lịch sử điều chỉnh minh bạch — hiện cho cả Nhân viên lẫn Quản lý
              ShiftAdjustmentTimeline(shift: shift, logs: adjustmentLogs),
              const SizedBox(height: 16),

              if (isManager) ...[
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  icon: const Icon(Icons.edit_calendar_rounded, size: 18),
                  label: const Text(
                    'Cộng / Trừ giờ · Sửa ca làm',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                  onPressed: () async {
                    final s = ref.read(sessionProvider);
                    if (s?.storeId == null) return;
                    Navigator.pop(ctx);
                    final saved = await showAdjustShiftTimeSheet(
                      context: context,
                      storeId: s!.storeId!,
                      shift: shift,
                      actorName: s.displayName,
                      salaryConfig: salaryCfg,
                    );
                    if (saved && context.mounted) {
                      ref.invalidate(_myShiftsProvider);
                      ref.invalidate(openShiftCCProvider);
                      ref.invalidate(_realtimeEarningsProvider);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            '✅ Đã lưu điều chỉnh ca & ghi nhật ký hiển thị cho nhân viên',
                          ),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(height: 8),
                if (shiftHasOvertime(shift, otThreshold) && !shift.isOtApproved) ...[
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kGreen,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                    icon: const Icon(Icons.stars_rounded, size: 18),
                    label: const Text(
                      'Duyệt Tăng Ca (OT)',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _showApproveOtDialog(context, ref, shift);
                    },
                  ),
                  const SizedBox(height: 8),
                ],
                if (shift.checkIsForgotClockout ||
                    shift.duration.inHours >= 14) ...[
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0284C7),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                    icon: const Icon(Icons.shield_rounded, size: 18),
                    label: const Text(
                      'Xác nhận ca quên chốt',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _showOverrideShiftDialog(context, ref, shift);
                    },
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF1565C0),
                    side: const BorderSide(color: Color(0xFF1565C0)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  label: const Text(
                    'Gán lại tên nhân viên',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await _openReassignShiftSheet(context, ref, shift);
                  },
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFC62828),
                    side: const BorderSide(color: Color(0xFFC62828)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text(
                    'Xoá ca rác / ca thử này',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        title: const Text('Xoá ca làm việc này?'),
                        content: Text(
                          'Bạn có chắc muốn xoá ca làm việc của "${shift.userName}" (${DateFormat('HH:mm dd/MM').format(shift.clockIn)}) không?',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: const Text('Huỷ'),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFC62828),
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('Xoá'),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true) {
                      Navigator.pop(ctx);
                      await StaffService.deleteShift(shift.id);
                      ref.invalidate(_myShiftsProvider);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('✅ Đã xoá ca làm việc'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    }
                  },
                ),
                const SizedBox(height: 8),
              ],

              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kNavy,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Đóng'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> _openReassignShiftSheet(
  BuildContext context,
  WidgetRef ref,
  ShiftRecord shift,
) async {
  final session = ref.read(sessionProvider);
  if (session?.storeId == null) return;
  final staffList = await StaffService.getStaffList(session!.storeId!);

  if (!context.mounted) return;

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Gán ca này cho nhân viên:',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: _kNavy,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Ca lúc ${DateFormat('HH:mm dd/MM/yyyy').format(shift.clockIn)}',
            style: const TextStyle(fontSize: 12, color: _kMuted),
          ),
          const SizedBox(height: 16),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: staffList.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final staff = staffList[i];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  leading: CircleAvatar(
                    backgroundColor: _kNavy.withValues(alpha: 0.1),
                    child: Text(
                      staff.name.isNotEmpty ? staff.name[0].toUpperCase() : '?',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: _kNavy,
                      ),
                    ),
                  ),
                  title: Text(
                    staff.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: Text(
                    staff.phone.isNotEmpty ? staff.phone : staff.role,
                    style: const TextStyle(fontSize: 12, color: _kMuted),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final ok = await StaffService.reassignShift(
                      shift.id,
                      staff.userId,
                    );
                    if (ok) {
                      ref.invalidate(_myShiftsProvider);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              '✅ Đã gán ca cho nhân viên ${staff.name}',
                            ),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    }
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _auditDetailRow(
  IconData icon,
  String label,
  String value, {
  Color? valueColor,
}) {
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 15, color: valueColor ?? _kNavy),
      const SizedBox(width: 6),
      Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: _kNavy,
        ),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          value,
          style: TextStyle(
            fontSize: 11,
            fontWeight: valueColor != null
                ? FontWeight.w700
                : FontWeight.normal,
            color: valueColor ?? _kMuted,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

// ─── CLOCK OUT EARNINGS DIALOG ────────────────────────────────────────────────

void _showClockOutEarningsDialog(
  BuildContext context,
  SingleShiftEarnings calc,
  RealtimeMonthlyEarnings? monthly,
) {
  final currencyFmt = NumberFormat('#,###', 'vi_VN');

  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: Colors.white,
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      title: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(
              color: Color(0xFFDCFCE7),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check_circle_rounded,
              color: _kGreen,
              size: 32,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'ĐÃ RA CA THÀNH CÔNG',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 16,
              color: _kNavy,
            ),
          ),
          Text(
            'Ra ca lúc ${DateFormat('HH:mm - dd/MM/yyyy').format(DateTime.now())}',
            style: const TextStyle(fontSize: 12, color: _kMuted),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Box 1: Money earned in this shift ──
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _kGreen.withValues(alpha: 0.3)),
            ),
            child: Column(
              children: [
                const Text(
                  'CỘNG VÀO LƯƠNG CA NÀY',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _kMuted,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '+ ${currencyFmt.format(calc.netPay)}đ',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    color: _kGreen,
                  ),
                ),
                const Divider(height: 16, thickness: 0.5),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Lương làm ${calc.totalHours.toStringAsFixed(1)}h:',
                      style: const TextStyle(fontSize: 12, color: _kNavy),
                    ),
                    Text(
                      '+${currencyFmt.format(calc.regularPay)}đ',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _kNavy,
                      ),
                    ),
                  ],
                ),
                if (calc.overtimePay > 0) ...[
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Tăng ca (${calc.overtimeHours.toStringAsFixed(1)}h):',
                        style: const TextStyle(fontSize: 12, color: _kGreen),
                      ),
                      Text(
                        '+${currencyFmt.format(calc.overtimePay)}đ',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _kGreen,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          // ── Box 2: Penalty / Deductions if any ──
          if (calc.deductionLate > 0 || calc.penaltyReasons.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _kRed.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, size: 16, color: _kRed),
                      SizedBox(width: 6),
                      Text(
                        'KHẤU TRỪ & LÝ DO LỖI',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: _kRed,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (calc.penaltyReasons.isNotEmpty)
                    ...calc.penaltyReasons.map(
                      (reason) => Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          '• $reason',
                          style: const TextStyle(
                            fontSize: 12,
                            color: _kRed,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    )
                  else
                    Text(
                      '• Khấu trừ vi phạm ca làm: -${currencyFmt.format(calc.deductionLate)}đ',
                      style: const TextStyle(
                        fontSize: 12,
                        color: _kRed,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
          ],

          // ── Box 3: Total Monthly Accumulator ──
          if (monthly != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: _kNavy.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.account_balance_wallet_rounded,
                        size: 16,
                        color: _kNavy,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Lương tích lũy tháng:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _kNavy,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${currencyFmt.format(monthly.totalEarnings)}đ',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: _kNavy,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
      actions: [
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () => Navigator.pop(context),
            style: ElevatedButton.styleFrom(
              backgroundColor: _kNavy,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Đã hiểu',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
          ),
        ),
      ],
    ),
  );
}

// ─── REALTIME EARNINGS CARD ───────────────────────────────────────────────────

class _StaffRealtimeEarningsCard extends ConsumerWidget {
  const _StaffRealtimeEarningsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_realtimeEarningsProvider);
    final currencyFmt = NumberFormat('#,###', 'vi_VN');
    final now = DateTime.now();

    return async.when(
      loading: () => Container(
        margin: const EdgeInsets.only(bottom: 20),
        height: 80,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Center(
          child: CircularProgressIndicator(color: _kNavy, strokeWidth: 2),
        ),
      ),
      error: (_, __) => const SizedBox.shrink(),
      data: (earnings) {
        if (earnings == null) return const SizedBox.shrink();

        return Container(
          margin: const EdgeInsets.only(bottom: 20),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [_kNavy, Color(0xFF2E376E)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: _kNavy.withValues(alpha: 0.2),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.stars_rounded,
                        color: Color(0xFFFBBF24),
                        size: 18,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'LƯƠNG TÍCH LŨY THÁNG ${now.month}/${now.year}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${earnings.shiftCount} ca làm',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '${currencyFmt.format(earnings.totalEarnings)}đ',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _SubStatItem(
                      icon: Icons.timer_rounded,
                      color: const Color(0xFF38BDF8),
                      label: 'Tổng giờ',
                      value: '${earnings.totalHours.toStringAsFixed(1)}h',
                    ),
                    Container(width: 1, height: 18, color: Colors.white24),
                    _SubStatItem(
                      icon: Icons.trending_up_rounded,
                      color: const Color(0xFF4ADE80),
                      label: 'Ghi nhận/OT',
                      value: '+${currencyFmt.format(earnings.totalBonus)}đ',
                    ),
                    Container(width: 1, height: 18, color: Colors.white24),
                    _SubStatItem(
                      icon: Icons.warning_rounded,
                      color: const Color(0xFFF87171),
                      label: 'Khấu trừ',
                      value:
                          '-${currencyFmt.format(earnings.totalDeductions)}đ',
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SubStatItem extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  const _SubStatItem({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 14, color: color),
      const SizedBox(width: 4),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 9,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    ],
  );
}

// ─── MANAGER APPROVE OT & OVERRIDE DIALOGS ────────────────────────────────────

Future<void> _showApproveOtDialog(
  BuildContext context,
  WidgetRef ref,
  ShiftRecord shift,
) async {
  final session = ref.read(sessionProvider);
  if (session?.storeId == null) return;
  final controller = TextEditingController(text: 'Đông khách cuối ngày');

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Row(
        children: [
          Icon(Icons.stars_rounded, color: _kGreen, size: 22),
          SizedBox(width: 8),
          Text(
            'Duyệt Tăng Ca (OT)',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Xác nhận duyệt OT cho ${shift.userName}?'),
          const SizedBox(height: 12),
          const Text(
            'Lý do tăng ca (bắt buộc):',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: _kNavy,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            decoration: InputDecoration(
              hintText: 'Nhập lý do tăng ca...',
              filled: true,
              fillColor: const Color(0xFFF3F4F6),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Huỷ', style: TextStyle(color: _kMuted)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: _kGreen,
            foregroundColor: Colors.white,
          ),
          child: const Text(
            'Xác nhận Duyệt OT',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );

  if (confirmed == true && controller.text.trim().isNotEmpty) {
    final ok = await StaffService.approveOt(
      shiftId: shift.id,
      otReason: controller.text.trim(),
      approvedBy: session?.displayName ?? 'Quản lý',
      storeId: session!.storeId!,
      staffName: shift.userName,
    );
    ref.invalidate(_myShiftsProvider);
    ref.invalidate(_realtimeEarningsProvider);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? '✅ Đã duyệt OT & ghi nhật ký hệ thống'
                : '❌ Không lưu được duyệt OT. Vui lòng thử lại.',
          ),
          backgroundColor: ok ? null : _kRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

Future<void> _showOverrideShiftDialog(
  BuildContext context,
  WidgetRef ref,
  ShiftRecord shift,
) async {
  final session = ref.read(sessionProvider);
  if (session?.storeId == null) return;
  final controller = TextEditingController(
    text: 'Xác nhận điều chỉnh giờ ra ca thực tế cho nhân viên',
  );
  final clockInLocal = shift.clockIn.toLocal();
  DateTime selectedClockOut =
      shift.clockOut?.toLocal() ?? clockInLocal.add(const Duration(hours: 8));
  if (!selectedClockOut.isAfter(clockInLocal)) {
    selectedClockOut = clockInLocal.add(const Duration(hours: 8));
  }
  bool nextDay =
      selectedClockOut.year != clockInLocal.year ||
      selectedClockOut.month != clockInLocal.month ||
      selectedClockOut.day != clockInLocal.day;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlgState) {
        final dur = selectedClockOut.difference(clockInLocal);
        final invalidOut = !selectedClockOut.isAfter(clockInLocal);
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Row(
            children: [
              Icon(Icons.shield_rounded, color: Color(0xFF0284C7), size: 22),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Xác nhận & sửa giờ ra ca',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Chọn lại giờ Ra ca thực tế của ${shift.userName} để khôi phục 100% lương đúng giờ làm:',
                  style: const TextStyle(fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Vào ca: ${DateFormat('HH:mm dd/MM/yyyy').format(clockInLocal)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _kMuted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () async {
                          final picked = await showFnbTimePicker(
                            context: ctx,
                            initialTime: TimeOfDay(
                              hour: selectedClockOut.hour,
                              minute: selectedClockOut.minute,
                            ),
                            title: 'Giờ ra ca thực tế',
                            subtitle:
                                'Chỉnh đúng giờ nhân viên nghỉ ca thực tế',
                            isEndPicker: true,
                            referenceStartTime: TimeOfDay(
                              hour: clockInLocal.hour,
                              minute: clockInLocal.minute,
                            ),
                            accentColor: const Color(0xFF0284C7),
                          );
                          if (picked != null) {
                            setDlgState(() {
                              final baseDay = DateTime(
                                clockInLocal.year,
                                clockInLocal.month,
                                clockInLocal.day,
                              );
                              var candidate = DateTime(
                                baseDay.year,
                                baseDay.month,
                                baseDay.day,
                                picked.hour,
                                picked.minute,
                              );
                              if (!candidate.isAfter(clockInLocal)) {
                                candidate = candidate.add(
                                  const Duration(days: 1),
                                );
                                nextDay = true;
                              } else if (nextDay) {
                                candidate = candidate.add(
                                  const Duration(days: 1),
                                );
                              }
                              selectedClockOut = candidate;
                            });
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFF0284C7),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.schedule_rounded,
                                size: 18,
                                color: Color(0xFF0284C7),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Giờ ra ca thực tế (chạm để đổi)',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: _kMuted,
                                      ),
                                    ),
                                    Text(
                                      DateFormat(
                                        'HH:mm · dd/MM/yyyy',
                                      ).format(selectedClockOut),
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: _kNavy,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(
                                Icons.edit_rounded,
                                size: 16,
                                color: Color(0xFF0284C7),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          ChoiceChip(
                            label: const Text(
                              'Cùng ngày',
                              style: TextStyle(fontSize: 11.5),
                            ),
                            selected: !nextDay,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => setDlgState(() {
                              nextDay = false;
                              selectedClockOut = DateTime(
                                clockInLocal.year,
                                clockInLocal.month,
                                clockInLocal.day,
                                selectedClockOut.hour,
                                selectedClockOut.minute,
                              );
                            }),
                          ),
                          const SizedBox(width: 6),
                          ChoiceChip(
                            label: const Text(
                              'Hôm sau (+1 ngày)',
                              style: TextStyle(fontSize: 11.5),
                            ),
                            selected: nextDay,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => setDlgState(() {
                              nextDay = true;
                              final nextD = DateTime(
                                clockInLocal.year,
                                clockInLocal.month,
                                clockInLocal.day,
                              ).add(const Duration(days: 1));
                              selectedClockOut = DateTime(
                                nextD.year,
                                nextD.month,
                                nextD.day,
                                selectedClockOut.hour,
                                selectedClockOut.minute,
                              );
                            }),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        invalidOut
                            ? '⚠️ Giờ ra ca phải sau giờ vào ca'
                            : 'Tổng thời lượng sau điều chỉnh: ${formatShiftDuration(dur.inMinutes)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: invalidOut ? _kRed : _kGreen,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Lý do điều chỉnh (bắt buộc):',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _kNavy,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: controller,
                  decoration: InputDecoration(
                    hintText: 'Nhập lý do điều chỉnh...',
                    filled: true,
                    fillColor: const Color(0xFFF3F4F6),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Huỷ', style: TextStyle(color: _kMuted)),
            ),
            ElevatedButton(
              onPressed: invalidOut ? null : () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
              ),
              child: const Text(
                'Lưu & xác nhận',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        );
      },
    ),
  );

  if (confirmed == true && controller.text.trim().isNotEmpty) {
    final ok = await StaffService.overrideShift(
      shiftId: shift.id,
      storeId: session!.storeId!,
      newClockOut: selectedClockOut,
      overrideReason: controller.text.trim(),
      approvedBy: session.displayName ?? 'Quản lý',
      staffName: shift.userName,
    );
    ref.invalidate(_myShiftsProvider);
    ref.invalidate(_realtimeEarningsProvider);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? '🛡️ Đã cập nhật giờ ra ca & ghi nhật ký hệ thống'
                : '❌ Không lưu được điều chỉnh ca. Vui lòng thử lại.',
          ),
          backgroundColor: ok ? null : _kRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}
