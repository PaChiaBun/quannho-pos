import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/kho_theme.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../../core/utils/string_utils.dart';
import '../../../modules/kho/providers/kho_providers.dart';
import '../../../modules/kho/repository/kho_repository.dart';
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';

// ─────────────────────────────────────────────────────────────────────────────
// RECIPE FORM SCREEN v2 — Tạo/Sửa công thức thông minh:
// - BottomSheet tìm kiếm không dấu cho món POS & nguyên liệu / công thức con
// - Tạo nhanh Bán thành phẩm (product_type = 'semi_finished')
// - Cấu hình định lượng theo Size / Modifier (×hệ số + nguyên liệu cộng thêm)
// - Hạn dùng bán thành phẩm (shelf_life_hours) + Các bước chế biến (SOP)
// ─────────────────────────────────────────────────────────────────────────────

class RecipeFormScreen extends ConsumerStatefulWidget {
  final RecipeModel? existing;
  final String? initialPosProductId;
  const RecipeFormScreen({super.key, this.existing, this.initialPosProductId});

  @override
  ConsumerState<RecipeFormScreen> createState() => _RecipeFormScreenState();
}

class _RecipeFormScreenState extends ConsumerState<RecipeFormScreen> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _servingSizeCtrl = TextEditingController(text: '1');
  final _shelfLifeCtrl = TextEditingController();
  final _newStepCtrl = TextEditingController();

  String? _category;
  String _servingUnit = 'phần';
  String? _linkedPosId;
  String? _linkedPosName;
  bool _loading = false;

  final List<_IngLine> _lines = [];
  final List<String> _sopSteps = [];
  List<ProductModifierRecipeRule> _modifiers = [];
  bool _loadingMods = false;

  static const _categories = [
    'Món chính',
    'Khai vị',
    'Tráng miệng',
    'Đồ uống',
    'Súp & Cháo',
    'Bán thành phẩm',
    '🧋 Topping',
    'Khác',
  ];
  static const _servingUnits = [
    'phần',
    'tô',
    'đĩa',
    'ly',
    'g',
    'kg',
    'ml',
    'lít',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.existing != null) {
      final e = widget.existing!;
      _nameCtrl.text = e.name;
      _descCtrl.text = e.description ?? '';
      _category = _categories.contains(e.category) ? e.category : null;
      _servingUnit = _servingUnits.contains(e.servingUnit) ? e.servingUnit : 'phần';
      _servingSizeCtrl.text = fmtQty(e.servingSize);
      if (e.shelfLifeHours != null && e.shelfLifeHours! > 0) {
        _shelfLifeCtrl.text = fmtQty(e.shelfLifeHours!);
      }
      _linkedPosId = e.posProductId;
      _sopSteps.addAll(e.sopSteps);
      for (final i in e.ingredients) {
        _lines.add(_IngLine(
          ingredientId: i.ingredientId,
          subRecipeId: i.subRecipeId,
          ingredientName: i.displayName,
          quantity: i.quantity,
          unit: i.unit,
          note: i.note,
          costLatest: i.ingredientCostLatest ?? 0,
          subRecipeCostPerUnit: i.subRecipeCostPerUnit ?? 0,
          productUnit: i.productUnit,
          convRate: i.conversionRate,
          convUnit: i.conversionUnit,
          wastePct: i.wastePct,
        ));
      }
      if (_linkedPosId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _linkedPosId != null) _loadModifiersFor(_linkedPosId!);
        });
      }
    } else if (widget.initialPosProductId != null) {
      _linkedPosId = widget.initialPosProductId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _linkedPosId != null) _loadModifiersFor(_linkedPosId!);
      });
    }
  }

  Future<void> _loadModifiersFor(String productId) async {
    setState(() => _loadingMods = true);
    try {
      final mods = await ref
          .read(khoProRepositoryProvider)
          .fetchProductModifiers(productId);
      if (mounted) {
        setState(() {
          _modifiers = mods;
          _loadingMods = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMods = false);
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _servingSizeCtrl.dispose();
    _shelfLifeCtrl.dispose();
    _newStepCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  double get _totalBatchCost =>
      _lines.fold(0.0, (s, l) => s + l.lineCostDisplay);

  double get _servingSizeVal =>
      (double.tryParse(_servingSizeCtrl.text.replaceAll(',', '.')) ?? 1)
          .clamp(0.01, 100000);

  @override
  Widget build(BuildContext context) {
    final stockAsync = ref.watch(allStockProvider);
    final posProducts = ref.watch(allProductsProvider);
    final allRecipes = ref.watch(recipesProvider).value ?? const <RecipeModel>[];
    final perms = ref.watch(khoProPermsProvider);
    final costMethod = ref.watch(khoCostMethodProvider).value ?? 'latest';
    final isEdit = widget.existing != null;

    // Tự điền tên món nếu mở từ danh sách món POS chưa có công thức
    if (!isEdit &&
        widget.initialPosProductId != null &&
        _nameCtrl.text.isEmpty &&
        posProducts.value != null) {
      final match = posProducts.value!
          .where((p) => p.id == widget.initialPosProductId)
          .firstOrNull;
      if (match != null) {
        _nameCtrl.text = match.name;
        _linkedPosName = match.name;
      }
    }

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      appBar: AppBar(
        backgroundColor: KhoTheme.navy,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          isEdit ? 'Sửa công thức' : 'Tạo công thức',
          style: GoogleFonts.plusJakartaSans(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        actions: [
          if (_nameCtrl.text.isNotEmpty && _lines.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                onPressed: _loading ? null : _submit,
                child: Text(
                  'LƯU',
                  style: GoogleFonts.plusJakartaSans(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // ── 1. Thông tin cơ bản ──────────────────────────────────────
              _buildSection('Thông tin món / bán thành phẩm', Icons.info_rounded),
              const SizedBox(height: 8),
              _buildCard(Column(children: [
                TextField(
                  controller: _nameCtrl,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: KhoTheme.ink,
                  ),
                  onChanged: (_) => setState(() {}),
                  decoration: KhoTheme.inputDecoration(hint: 'Tên công thức *'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _descCtrl,
                  maxLines: 2,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    color: KhoTheme.ink,
                  ),
                  decoration: KhoTheme.inputDecoration(
                    hint: 'Mô tả ngắn / lưu ý hương vị (tuỳ chọn)',
                  ),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _category,
                      hint: Text(
                        'Danh mục',
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          color: KhoTheme.muted,
                        ),
                      ),
                      decoration: KhoTheme.inputDecoration(hint: ''),
                      items: _categories
                          .map((c) => DropdownMenuItem(
                                value: c,
                                child: Text(
                                  c,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.plusJakartaSans(fontSize: 13),
                                ),
                              ))
                          .toList(),
                      onChanged: (v) => setState(() => _category = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 74,
                    child: TextField(
                      controller: _servingSizeCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        color: KhoTheme.ink,
                      ),
                      decoration: KhoTheme.inputDecoration(hint: '1').copyWith(
                        labelText: 'Đầu ra',
                        labelStyle: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  DropdownButton<String>(
                    value: _servingUnit,
                    underline: const SizedBox(),
                    items: _servingUnits
                        .map((u) => DropdownMenuItem(
                              value: u,
                              child: Text(
                                u,
                                style: GoogleFonts.plusJakartaSans(fontSize: 13),
                              ),
                            ))
                        .toList(),
                    onChanged: (v) => setState(() => _servingUnit = v!),
                  ),
                ]),
                const SizedBox(height: 10),
                TextField(
                  controller: _shelfLifeCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    color: KhoTheme.ink,
                  ),
                  decoration: KhoTheme.inputDecoration(
                    hint: 'VD: 24 (cốt trà), 6 (trân châu) — bỏ trống nếu không giới hạn',
                  ).copyWith(
                    labelText: 'Hạn dùng sau khi nấu / pha (giờ, tuỳ chọn)',
                    labelStyle: const TextStyle(fontSize: 11.5),
                    suffixText: 'giờ',
                  ),
                ),
              ])),

              const SizedBox(height: 16),

              // ── 2. Gắn sản phẩm POS hoặc Bán thành phẩm (có tìm kiếm) ────
              _buildSection('Gắn menu POS / Kho thành phẩm', Icons.link_rounded),
              const SizedBox(height: 8),
              _buildCard(posProducts.when(
                loading: () => const SizedBox(
                  height: 70,
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (_, _) => const SizedBox.shrink(),
                data: (products) {
                  final linkedProd = _linkedPosId == null
                      ? null
                      : products.where((p) => p.id == _linkedPosId).firstOrNull;
                  final displayName =
                      linkedProd?.name ?? _linkedPosName ?? '— Chưa gắn sản phẩm —';
                  final isSemi = linkedProd != null &&
                      (linkedProd.productType == 'semi_finished' ||
                          linkedProd.productType == 'ingredient');

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: () => _pickLinkedProduct(products),
                              borderRadius: BorderRadius.circular(10),
                              child: InputDecorator(
                                decoration: KhoTheme.inputDecoration(hint: '')
                                    .copyWith(
                                  labelText: 'Sản phẩm gắn công thức (gõ để tìm)',
                                  suffixIcon: const Icon(Icons.search_rounded),
                                ),
                                child: Text(
                                  displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13.5,
                                    fontWeight: _linkedPosId != null
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: _linkedPosId != null
                                        ? KhoTheme.ink
                                        : KhoTheme.muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (_linkedPosId != null)
                            IconButton(
                              tooltip: 'Bỏ gắn',
                              icon: const Icon(
                                Icons.close_rounded,
                                color: KhoTheme.muted,
                                size: 20,
                              ),
                              onPressed: () => setState(() {
                                _linkedPosId = null;
                                _linkedPosName = null;
                                _modifiers = [];
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Flexible(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 34),
                              ),
                              onPressed: _createSemiFinishedDialog,
                              icon: const Icon(Icons.blender_rounded, size: 15),
                              label: const Text(
                                '+ Tạo nhanh Bán thành phẩm',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (linkedProd != null) ...[
                        const SizedBox(height: 8),
                        if (isSemi)
                          _buildSemiNotice(linkedProd)
                        else
                          Row(children: [
                            const Icon(
                              Icons.check_circle_rounded,
                              size: 14,
                              color: KhoTheme.green,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                'Khi bán "${linkedProd.name}" → tự động trừ kho'
                                '${_servingSizeVal > 1 ? ' (tự chia đều cho ${fmtQty(_servingSizeVal)} $_servingUnit)' : ''}',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11.5,
                                  color: KhoTheme.green,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ]),
                      ],
                    ],
                  );
                },
              )),

              // ── 2b. Điều chỉnh định lượng theo Size / Tuỳ chọn (Modifier) ─
              if (_linkedPosId != null && (_loadingMods || _modifiers.isNotEmpty)) ...[
                const SizedBox(height: 16),
                _buildSection(
                  'Định lượng theo Size / Tuỳ chọn (${_modifiers.length})',
                  Icons.tune_rounded,
                ),
                const SizedBox(height: 8),
                _buildCard(
                  _loadingMods
                      ? const Center(child: CircularProgressIndicator())
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Chạm từng tuỳ chọn để cài hệ số nhân công thức (VD: Size L ×1.35) hoặc nguyên liệu cộng thêm (VD: Thêm shot +18g cà phê).',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11.5,
                                color: KhoTheme.muted,
                              ),
                            ),
                            const SizedBox(height: 8),
                            for (final mod in _modifiers)
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  '${mod.groupName}: ${mod.name}',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  _modifierRuleSummary(
                                    mod,
                                    stockAsync.value ?? const [],
                                  ),
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 11.5,
                                    color: mod.hasRule
                                        ? KhoTheme.violet
                                        : KhoTheme.muted,
                                    fontWeight: mod.hasRule
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.edit_rounded,
                                  size: 16,
                                  color: KhoTheme.violet,
                                ),
                                onTap: () => _editModifierRule(
                                  mod,
                                  stockAsync.value ?? const [],
                                ),
                              ),
                          ],
                        ),
                ),
              ],

              const SizedBox(height: 16),

              // ── 3. Định lượng nguyên liệu & công thức con ────────────────
              _buildSection(
                'Định lượng nguyên liệu (${_lines.length})',
                Icons.egg_alt_rounded,
              ),
              const SizedBox(height: 8),
              stockAsync.when(
                loading: () => const SizedBox(
                  height: 100,
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Text('Lỗi kho: $e'),
                data: (stockItems) {
                  final otherRecipes = allRecipes
                      .where((r) => r.id != widget.existing?.id)
                      .toList();
                  return Column(
                    children: [
                      ..._lines.asMap().entries.map(
                            (entry) => _IngLineCard(
                              key: ValueKey(entry.value),
                              line: entry.value,
                              allStock: stockItems,
                              otherRecipes: otherRecipes,
                              costMethod: costMethod,
                              canViewCost: perms.canViewCost,
                              onRemove: () =>
                                  setState(() => _lines.removeAt(entry.key)),
                              onChanged: () => setState(() {}),
                            ),
                          ),
                      const SizedBox(height: 8),
                      _buildAddIngButton(
                        () => setState(() => _lines.add(_IngLine())),
                      ),
                    ],
                  );
                },
              ),

              const SizedBox(height: 16),

              // ── 4. Các bước chế biến SOP (cho Bếp / Bar) ─────────────────
              _buildSection(
                'Các bước chế biến / SOP (${_sopSteps.length})',
                Icons.checklist_rounded,
              ),
              const SizedBox(height: 8),
              _buildCard(Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < _sopSteps.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 22,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: KhoTheme.violet.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: KhoTheme.violet,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _sopSteps[i],
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                color: KhoTheme.ink,
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => setState(() => _sopSteps.removeAt(i)),
                            child: const Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: KhoTheme.red,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _newStepCtrl,
                          style: GoogleFonts.plusJakartaSans(fontSize: 13),
                          decoration: KhoTheme.inputDecoration(
                            hint: 'VD: Ủ trà 10 phút với nước 90°C, lọc bỏ bã...',
                          ),
                          onSubmitted: (_) => _addSopStep(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        style: IconButton.styleFrom(
                          backgroundColor: KhoTheme.violet,
                        ),
                        onPressed: _addSopStep,
                        icon: const Icon(Icons.add_rounded, color: Colors.white),
                      ),
                    ],
                  ),
                ],
              )),

              const SizedBox(height: 80),
            ],
          ),
        ),
        _buildFooter(canViewCost: perms.canViewCost),
      ]),
    );
  }

  void _addSopStep() {
    final text = _newStepCtrl.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _sopSteps.add(text);
      _newStepCtrl.clear();
    });
  }

  Widget _buildSemiNotice(dynamic p) {
    final unit = (p.unit as String?) ?? '';
    final size = _servingSizeVal;
    final warn = recipeUnitWarning(
      recipeUnit: _servingUnit,
      productUnit: unit,
      conversionRate: (p.conversionRate as double?) ?? 0,
      conversionUnit: (p.conversionUnit as String?) ?? '',
    );
    final out = convertRecipeIngredientQty(
      size,
      _servingUnit,
      unit,
      conversionRate: (p.conversionRate as double?) ?? 0,
      conversionUnit: (p.conversionUnit as String?) ?? '',
    );
    return Text(
      warn != null
          ? 'Mỗi mẻ ra ${fmtQty(size)} $_servingUnit nhưng kho "${p.name}" tính bằng "$unit" — $warn'
          : 'Hoàn thành lệnh sản xuất 1 mẻ → nhập ${fmtQty(out)} $unit "${p.name}" vào kho.',
      style: GoogleFonts.plusJakartaSans(
        fontSize: 11.5,
        height: 1.3,
        color: warn != null ? KhoTheme.amber : KhoTheme.green,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  String _modifierRuleSummary(
    ProductModifierRecipeRule mod,
    List<StockItem> stock,
  ) {
    final parts = <String>[];
    if (mod.recipeMultiplier != null &&
        mod.recipeMultiplier! > 0 &&
        mod.recipeMultiplier != 1.0) {
      parts.add('Nhân công thức ×${fmtQty(mod.recipeMultiplier!)}');
    }
    if (mod.extraIngredientId != null && (mod.extraIngredientQty ?? 0) > 0) {
      final name = stock
              .where((s) => s.id == mod.extraIngredientId)
              .firstOrNull
              ?.name ??
          'Nguyên liệu';
      parts.add(
        '+ ${fmtQty(mod.extraIngredientQty!)} ${mod.extraIngredientUnit ?? ''} $name',
      );
    }
    return parts.isEmpty ? 'Chưa chỉnh định lượng (dùng định lượng gốc)' : parts.join(' · ');
  }

  Future<void> _pickLinkedProduct(List<dynamic> products) async {
    final picked = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        String q = '';
        return StatefulBuilder(
          builder: (ctx, setM) {
            final filtered = products
                .where((p) => (p.name as String).containsSearch(q))
                .toList();
            return SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.78,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      autofocus: true,
                      onChanged: (v) => setM(() => q = v),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search_rounded),
                        hintText: 'Tìm món bán POS hoặc bán thành phẩm...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, idx) {
                        final p = filtered[idx];
                        final type = (p.productType as String?) ?? 'finished';
                        final badge = type == 'semi_finished'
                            ? 'Bán thành phẩm'
                            : type == 'ingredient'
                                ? 'Nguyên liệu'
                                : (p.category as String? ?? 'Món bán');
                        return ListTile(
                          title: Text(p.name as String),
                          subtitle: Text('$badge · đơn vị: ${p.unit}'),
                          trailing: p.id == _linkedPosId
                              ? const Icon(Icons.check_rounded, color: KhoTheme.green)
                              : null,
                          onTap: () => Navigator.pop(ctx, p),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    if (picked != null && mounted) {
      setState(() {
        _linkedPosId = picked.id as String;
        _linkedPosName = picked.name as String;
        if (_nameCtrl.text.trim().isEmpty) {
          _nameCtrl.text = _linkedPosName!;
        }
      });
      await _loadModifiersFor(_linkedPosId!);
    }
  }

  Future<void> _createSemiFinishedDialog() async {
    final nameCtrl = TextEditingController(text: _nameCtrl.text.trim());
    String unit = _servingUnit == 'lít' ? 'ml' : _servingUnit;
    final shelfCtrl = TextEditingController(text: _shelfLifeCtrl.text.trim());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(
            'Tạo Bán thành phẩm mới',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Tên bán thành phẩm (VD: Cốt trà đen)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: const ['ml', 'g', 'kg', 'lít', 'phần', 'hộp', 'chai']
                        .contains(unit)
                    ? unit
                    : 'ml',
                decoration: const InputDecoration(
                  labelText: 'Đơn vị lưu kho',
                  border: OutlineInputBorder(),
                ),
                items: const ['ml', 'g', 'kg', 'lít', 'phần', 'hộp', 'chai']
                    .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                    .toList(),
                onChanged: (v) => setD(() => unit = v ?? 'ml'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: shelfCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Hạn dùng sau khi nấu (giờ, tuỳ chọn)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Tạo & Gắn ngay'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || nameCtrl.text.trim().isEmpty) return;
    try {
      final shelf = double.tryParse(shelfCtrl.text.trim().replaceAll(',', '.'));
      final id = await ref
          .read(khoProRepositoryProvider)
          .createSemiFinishedProduct(
            name: nameCtrl.text.trim(),
            unit: unit,
            shelfLifeHours: shelf,
          );
      if (mounted) {
        setState(() {
          _linkedPosId = id;
          _linkedPosName = nameCtrl.text.trim();
          _category = 'Bán thành phẩm';
          if (shelf != null && shelf > 0 && _shelfLifeCtrl.text.isEmpty) {
            _shelfLifeCtrl.text = fmtQty(shelf);
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Đã tạo bán thành phẩm "${nameCtrl.text.trim()}"')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi: $e'), backgroundColor: KhoTheme.red),
        );
      }
    }
  }

  Future<void> _editModifierRule(
    ProductModifierRecipeRule mod,
    List<StockItem> stock,
  ) async {
    final multCtrl = TextEditingController(
      text: mod.recipeMultiplier != null ? fmtQty(mod.recipeMultiplier!) : '',
    );
    final qtyCtrl = TextEditingController(
      text: mod.extraIngredientQty != null ? fmtQty(mod.extraIngredientQty!) : '',
    );
    String? extraId = mod.extraIngredientId;
    String extraUnit = mod.extraIngredientUnit ?? 'gram';
    final ingList = stock
        .where((s) =>
            s.productType == 'ingredient' || s.productType == 'semi_finished')
        .toList();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(
            'Định lượng cho "${mod.name}"',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: multCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Hệ số nhân công thức gốc (VD: 1.35 cho Size L)',
                    hintText: 'Để trống = 1 (không đổi)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final v in ['0.75', '1', '1.25', '1.35', '1.5', '2'])
                      ActionChip(
                        label: Text('×$v'),
                        onPressed: () => setD(() => multCtrl.text = v),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: ingList.any((s) => s.id == extraId) ? extraId : null,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Nguyên liệu cộng thêm (tuỳ chọn)',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('— Không cộng thêm —'),
                    ),
                    ...ingList.map(
                      (s) => DropdownMenuItem<String?>(
                        value: s.id,
                        child: Text(s.name, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: (v) => setD(() {
                    extraId = v;
                    final m = ingList.where((s) => s.id == v).firstOrNull;
                    if (m != null) {
                      extraUnit = m.conversionUnit.isNotEmpty
                          ? m.conversionUnit
                          : m.unit;
                    }
                  }),
                ),
                if (extraId != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: qtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'SL cộng thêm',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 90,
                        child: DropdownButtonFormField<String>(
                          initialValue: _IngLineCardState._units.contains(extraUnit)
                              ? extraUnit
                              : 'gram',
                          decoration: const InputDecoration(
                            labelText: 'Đơn vị',
                            border: OutlineInputBorder(),
                          ),
                          items: _IngLineCardState._units
                              .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                              .toList(),
                          onChanged: (v) => setD(() => extraUnit = v ?? 'gram'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Lưu quy tắc'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final mult = double.tryParse(multCtrl.text.trim().replaceAll(',', '.'));
    final extraQty = double.tryParse(qtyCtrl.text.trim().replaceAll(',', '.'));
    await ref.read(khoProRepositoryProvider).updateModifierRecipeRule(
          modifierId: mod.id,
          recipeMultiplier: (mult != null && mult > 0 && mult != 1.0) ? mult : null,
          extraIngredientId: (extraId != null && (extraQty ?? 0) > 0) ? extraId : null,
          extraIngredientQty: (extraId != null && (extraQty ?? 0) > 0) ? extraQty : null,
          extraIngredientUnit: (extraId != null && (extraQty ?? 0) > 0) ? extraUnit : null,
        );
    if (_linkedPosId != null) await _loadModifiersFor(_linkedPosId!);
  }

  Widget _buildSection(String label, IconData icon) => Row(children: [
        Icon(icon, size: 15, color: KhoTheme.violet),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: KhoTheme.navy,
            ),
          ),
        ),
      ]);

  Widget _buildCard(Widget child) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: KhoTheme.card,
          borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
          border: Border.all(color: KhoTheme.border),
          boxShadow: KhoTheme.subtleShadow,
        ),
        child: child,
      );

  Widget _buildAddIngButton(VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            color: KhoTheme.card,
            borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
            border: Border.all(color: KhoTheme.violet.withValues(alpha: 0.5)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.add_circle_rounded, color: KhoTheme.violet, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Thêm nguyên liệu / công thức con',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: KhoTheme.violet,
                  ),
                ),
              ),
            ]),
          ),
        ),
      );

  Widget _buildFooter({required bool canViewCost}) {
    final perUnit =
        _servingSizeVal > 1 ? _totalBatchCost / _servingSizeVal : _totalBatchCost;
    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(context).padding.bottom + 14,
      ),
      decoration: BoxDecoration(
        color: KhoTheme.card,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Row(children: [
        if (canViewCost) ...[
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _servingSizeVal > 1
                      ? 'Giá vốn/${fmtQty(_servingSizeVal)} $_servingUnit (1 $_servingUnit ≈ ${fmtMoney(perUnit)})'
                      : 'Giá vốn/$_servingUnit',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10.5,
                    color: KhoTheme.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    fmtMoney(_totalBatchCost),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: KhoTheme.navy,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          flex: 6,
          child: SizedBox(
            height: 50,
            child: ElevatedButton(
              onPressed: (_nameCtrl.text.trim().isNotEmpty &&
                      _lines.isNotEmpty &&
                      !_loading)
                  ? _submit
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: KhoTheme.violet,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(KhoTheme.radiusButton),
                ),
                disabledBackgroundColor: KhoTheme.muted,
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
                  : Text(
                      widget.existing != null
                          ? 'Cập nhật công thức'
                          : 'Lưu công thức',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            ),
          ),
        ),
      ]),
    );
  }

  Future<void> _submit() async {
    HapticFeedback.mediumImpact();
    setState(() => _loading = true);
    try {
      final shelfHours =
          double.tryParse(_shelfLifeCtrl.text.trim().replaceAll(',', '.'));
      final ingredients = _lines
          .where((l) => l.ingredientId != null || l.subRecipeId != null)
          .map(
            (l) => RecipeIngredientModel(
              id: '',
              recipeId: '',
              ingredientId: l.ingredientId,
              subRecipeId: l.subRecipeId,
              quantity: l.quantity,
              unit: l.unit,
              note: l.note,
              yieldFactor: l.yieldFactor,
              ingredientName: l.ingredientName,
              ingredientCostLatest: l.costLatest,
              subRecipeCostPerUnit: l.subRecipeCostPerUnit,
              productUnit: l.productUnit,
              conversionRate: l.convRate,
              conversionUnit: l.convUnit,
            ),
          )
          .toList();

      if (ingredients.isEmpty) {
        throw Exception('Chọn ít nhất 1 nguyên liệu hoặc công thức con');
      }

      if (widget.existing != null) {
        await ref.read(khoProRepositoryProvider).updateRecipe(
              widget.existing!.id,
              name: _nameCtrl.text.trim(),
              description: _descCtrl.text.trim().isEmpty
                  ? null
                  : _descCtrl.text.trim(),
              category: _category,
              servingSize: _servingSizeVal,
              servingUnit: _servingUnit,
              posProductId: _linkedPosId,
              sopSteps: _sopSteps,
              shelfLifeHours: (shelfHours != null && shelfHours > 0) ? shelfHours : null,
              updateShelfLife: true,
              ingredients: ingredients,
            );
      } else {
        await ref.read(khoProRepositoryProvider).createRecipe(
              name: _nameCtrl.text.trim(),
              description: _descCtrl.text.trim().isEmpty
                  ? null
                  : _descCtrl.text.trim(),
              category: _category,
              servingSize: _servingSizeVal,
              servingUnit: _servingUnit,
              posProductId: _linkedPosId,
              sopSteps: _sopSteps,
              shelfLifeHours: (shelfHours != null && shelfHours > 0) ? shelfHours : null,
              ingredients: ingredients,
            );
      }

      HapticFeedback.heavyImpact();
      if (mounted) {
        ref.invalidate(recipesProvider);
        ref.invalidate(sellPriceMapProvider);
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Đã lưu công thức "${_nameCtrl.text.trim()}"'),
          backgroundColor: KhoTheme.green,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Lỗi: $e'),
          backgroundColor: KhoTheme.red,
        ));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// INGREDIENT LINE DATA
// ─────────────────────────────────────────────────────────────────────────────
class _IngLine {
  String? ingredientId;
  String? subRecipeId;
  String ingredientName;
  double quantity;
  String unit;
  String? note;
  double costLatest;
  double subRecipeCostPerUnit;
  String productUnit;
  double convRate;
  String convUnit;
  double wastePct;
  final TextEditingController qtyCtrl;
  final TextEditingController noteCtrl;
  final TextEditingController wasteCtrl;

  _IngLine({
    this.ingredientId,
    this.subRecipeId,
    this.ingredientName = '',
    this.quantity = 1,
    this.unit = 'gram',
    this.note,
    this.costLatest = 0,
    this.subRecipeCostPerUnit = 0,
    this.productUnit = '',
    this.convRate = 0,
    this.convUnit = '',
    this.wastePct = 0,
  })  : qtyCtrl = TextEditingController(
          text: quantity == quantity.truncateToDouble()
              ? quantity.toInt().toString()
              : quantity.toStringAsFixed(2),
        ),
        noteCtrl = TextEditingController(text: note ?? ''),
        wasteCtrl = TextEditingController(
          text: wastePct == 0 ? '0' : wastePct.toInt().toString(),
        );

  bool get isSubRecipe => subRecipeId != null && ingredientId == null;
  double get yieldFactor => wastePct >= 100 ? 0.01 : 1.0 - (wastePct / 100.0);
  double get actualQuantity => yieldFactor > 0 ? quantity / yieldFactor : quantity;

  double get lineCostDisplay {
    final actualQty = actualQuantity;
    if (isSubRecipe) return subRecipeCostPerUnit * actualQty;
    return recipeUnitCost(
          costPerStockUnit: costLatest,
          recipeUnit: unit,
          productUnit: productUnit.isEmpty ? unit : productUnit,
          conversionRate: convRate,
          conversionUnit: convUnit,
        ) *
        actualQty;
  }

  void dispose() {
    qtyCtrl.dispose();
    noteCtrl.dispose();
    wasteCtrl.dispose();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// INGREDIENT LINE CARD (Searchable BottomSheet + Sub-Recipe support)
// ─────────────────────────────────────────────────────────────────────────────
class _IngLineCard extends StatefulWidget {
  final _IngLine line;
  final List<StockItem> allStock;
  final List<RecipeModel> otherRecipes;
  final String costMethod;
  final bool canViewCost;
  final VoidCallback onRemove;
  final VoidCallback onChanged;

  const _IngLineCard({
    super.key,
    required this.line,
    required this.allStock,
    required this.otherRecipes,
    required this.costMethod,
    required this.canViewCost,
    required this.onRemove,
    required this.onChanged,
  });

  @override
  State<_IngLineCard> createState() => _IngLineCardState();
}

class _IngLineCardState extends State<_IngLineCard> {
  static const _units = [
    'gram',
    'kg',
    'ml',
    'lít',
    'hộp',
    'lon',
    'chai',
    'gói',
    'chiếc',
    'cái',
    'muỗng',
    'chén',
    'phần',
    'ly',
  ];

  Future<void> _pickIngredientOrSubRecipe() async {
    final result = await showModalBottomSheet<({bool isSub, Object value})>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        String q = '';
        int tab = widget.line.isSubRecipe ? 1 : 0;
        return StatefulBuilder(
          builder: (ctx, setM) {
            final stockList = widget.allStock
                .where((p) => p.name.containsSearch(q))
                .toList()
              ..sort((a, b) {
                final aIng = a.productType == 'ingredient' ||
                    a.productType == 'semi_finished';
                final bIng = b.productType == 'ingredient' ||
                    b.productType == 'semi_finished';
                if (aIng != bIng) return aIng ? -1 : 1;
                return a.name.toLowerCase().compareTo(b.name.toLowerCase());
              });
            final recList = widget.otherRecipes
                .where((r) => r.name.containsSearch(q))
                .toList();

            return SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.78,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                    child: TextField(
                      autofocus: true,
                      onChanged: (v) => setM(() => q = v),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search_rounded),
                        hintText: 'Tìm nguyên liệu hoặc công thức con...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: SegmentedButton<int>(
                      segments: [
                        ButtonSegment(
                          value: 0,
                          label: Text('Nguyên liệu (${stockList.length})'),
                        ),
                        ButtonSegment(
                          value: 1,
                          label: Text('Công thức con (${recList.length})'),
                        ),
                      ],
                      selected: {tab},
                      onSelectionChanged: (s) => setM(() => tab = s.first),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: tab == 0
                        ? ListView.builder(
                            itemCount: stockList.length,
                            itemBuilder: (_, i) {
                              final p = stockList[i];
                              final badge = p.productType == 'semi_finished'
                                  ? '[Bán TP]'
                                  : p.productType == 'ingredient'
                                      ? '[NL]'
                                      : '[${p.category ?? 'Hàng'}]';
                              return ListTile(
                                title: Text('${p.name} $badge'),
                                subtitle: Text(
                                  'Tồn: ${p.stockLabel} · ĐV: ${p.unit}'
                                  '${p.conversionRate > 0 ? ' (1 ${p.unit} = ${fmtQty(p.conversionRate)} ${p.conversionUnit})' : ''}',
                                ),
                                onTap: () => Navigator.pop(
                                  ctx,
                                  (isSub: false, value: p),
                                ),
                              );
                            },
                          )
                        : ListView.builder(
                            itemCount: recList.length,
                            itemBuilder: (_, i) {
                              final r = recList[i];
                              return ListTile(
                                leading: const Icon(
                                  Icons.account_tree_rounded,
                                  color: KhoTheme.violet,
                                ),
                                title: Text(r.name),
                                subtitle: Text(
                                  '1 mẻ = ${fmtQty(r.servingSize)} ${r.servingUnit}',
                                ),
                                onTap: () => Navigator.pop(
                                  ctx,
                                  (isSub: true, value: r),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (result == null) return;
    setState(() {
      final line = widget.line;
      if (!result.isSub) {
        final p = result.value as StockItem;
        line.ingredientId = p.id;
        line.subRecipeId = null;
        line.ingredientName = p.name;
        line.productUnit = p.unit;
        line.convRate = p.conversionRate;
        line.convUnit = p.conversionUnit;
        line.costLatest = effectiveUnitCost(
          p.costPriceLatest,
          p.costPrice,
          method: widget.costMethod,
        );
        line.subRecipeCostPerUnit = 0;
        if (p.conversionRate > 0 && p.conversionUnit.isNotEmpty) {
          line.unit = _units.contains(p.conversionUnit) ? p.conversionUnit : p.conversionUnit;
        } else {
          line.unit = _units.contains(p.unit) ? p.unit : 'gram';
        }
      } else {
        final r = result.value as RecipeModel;
        line.ingredientId = null;
        line.subRecipeId = r.id;
        line.ingredientName = '${r.name} (CT con)';
        line.productUnit = r.servingUnit;
        line.convRate = 0;
        line.convUnit = '';
        line.unit = _units.contains(r.servingUnit) ? r.servingUnit : 'ml';
        line.subRecipeCostPerUnit =
            r.servingSize > 0 ? r.costPerServing / r.servingSize : r.costPerServing;
      }
    });
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final subtotal = line.lineCostDisplay;
    final hasWaste = line.wastePct > 0;
    final prod = line.ingredientId == null
        ? null
        : widget.allStock.where((p) => p.id == line.ingredientId).firstOrNull;
    final unitWarn = prod == null
        ? null
        : recipeUnitWarning(
            recipeUnit: line.unit,
            productUnit: prod.unit,
            conversionRate: prod.conversionRate,
            conversionUnit: prod.conversionUnit,
          );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: KhoTheme.violet.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
        border: Border.all(
          color: hasWaste
              ? KhoTheme.amber.withValues(alpha: 0.4)
              : KhoTheme.border,
        ),
        boxShadow: KhoTheme.subtleShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(KhoTheme.radiusCard - 1),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: line.isSubRecipe
                    ? const Color(0xFF0284C7)
                    : hasWaste
                        ? KhoTheme.amber
                        : KhoTheme.violet,
                width: 4,
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(children: [
              Row(children: [
                Expanded(
                  child: InkWell(
                    onTap: _pickIngredientOrSubRecipe,
                    borderRadius: BorderRadius.circular(10),
                    child: InputDecorator(
                      decoration: KhoTheme.inputDecoration(hint: '').copyWith(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 9,
                        ),
                        prefixIcon: Icon(
                          line.isSubRecipe
                              ? Icons.account_tree_rounded
                              : Icons.egg_alt_rounded,
                          color: line.isSubRecipe
                              ? const Color(0xFF0284C7)
                              : KhoTheme.violet,
                          size: 17,
                        ),
                        suffixIcon: const Icon(Icons.search_rounded, size: 17),
                      ),
                      child: Text(
                        line.ingredientName.isNotEmpty
                            ? line.ingredientName
                            : 'Chọn nguyên liệu / công thức con...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: line.ingredientName.isNotEmpty
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: line.ingredientName.isNotEmpty
                              ? KhoTheme.ink
                              : KhoTheme.muted,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: widget.onRemove,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: KhoTheme.red.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.remove_rounded,
                      color: KhoTheme.red,
                      size: 15,
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: line.qtyCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: KhoTheme.ink,
                    ),
                    onChanged: (v) {
                      line.quantity =
                          double.tryParse(v.replaceAll(',', '.')) ?? 1;
                      widget.onChanged();
                    },
                    decoration: KhoTheme.inputDecoration(hint: '').copyWith(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      labelText: 'Số lượng',
                      labelStyle: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        color: KhoTheme.muted,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: _units.contains(line.unit) ? line.unit : _units[0],
                    decoration: KhoTheme.inputDecoration(hint: '').copyWith(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                      labelText: 'Đơn vị',
                      labelStyle: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        color: KhoTheme.muted,
                      ),
                    ),
                    items: _units
                        .map((u) => DropdownMenuItem(
                              value: u,
                              child: Text(
                                u,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(fontSize: 13),
                              ),
                            ))
                        .toList(),
                    onChanged: (v) {
                      setState(() => line.unit = v!);
                      widget.onChanged();
                    },
                  ),
                ),
                if (widget.canViewCost && subtotal > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: KhoTheme.green.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '= ${fmtMoney(subtotal)}',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: KhoTheme.green,
                      ),
                    ),
                  ),
                ],
              ]),
              if (unitWarn != null)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: KhoTheme.amber.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: KhoTheme.amber.withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        size: 16,
                        color: KhoTheme.amber,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          unitWarn,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11.5,
                            height: 1.3,
                            fontWeight: FontWeight.w600,
                            color: KhoTheme.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Row(children: [
                const Icon(
                  Icons.recycling_rounded,
                  size: 14,
                  color: KhoTheme.amber,
                ),
                const SizedBox(width: 6),
                Text(
                  'Hao phí sơ chế:',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: KhoTheme.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                SizedBox(
                  width: 62,
                  child: TextField(
                    controller: line.wasteCtrl,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: hasWaste ? KhoTheme.amber : KhoTheme.ink,
                    ),
                    onTap: () => line.wasteCtrl.selection = TextSelection(
                      baseOffset: 0,
                      extentOffset: line.wasteCtrl.text.length,
                    ),
                    onChanged: (v) {
                      setState(() {
                        line.wastePct = (double.tryParse(v) ?? 0).clamp(0, 99);
                      });
                      widget.onChanged();
                    },
                    decoration: KhoTheme.inputDecoration(hint: '0').copyWith(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 5,
                      ),
                      suffixText: '%',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: hasWaste
                      ? Text(
                          'Trừ ${fmtQty(line.actualQuantity)} ${line.unit}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: KhoTheme.amber,
                          ),
                          overflow: TextOverflow.ellipsis,
                        )
                      : Text(
                          '(0% = không hao phí)',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            color: KhoTheme.muted,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
