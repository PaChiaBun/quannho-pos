// Tab 3 (Gói & hạn dùng thử — giữ nguyên cổng thu phí Đợt A) + Tab 4 (Hỗ trợ chủ quán).
'use strict';

(function () {
  const QN = window.QNAdmin;
  const { $, el, clear, fmtN, fmtMoney, fmtDay, fmtD, ago, vnToday, nn, parseVnd,
          adminErrText, isAuthErr, rpc, toast, emptyBox, errorBox, showSkeletons, telLink, section, planBadges,
          openDrawerPanel, askConfirm, openForm, setLastReload, state } = QN;

  // ── TAB GÓI & HẠN DÙNG THỬ ──────────────────────────────────────────────────
  const pl = { filter: 'all', search: '', offset: 0, limit: 30, rows: [], total: 0 };
  const bl = { filter: 'pending', search: '' };
  let plTimer = null;
  let blTimer = null;
  let plContactDirty = false;

  const BANKS = [
    ['970436', 'Vietcombank'], ['970415', 'VietinBank'], ['970418', 'BIDV'], ['970405', 'Agribank'],
    ['970407', 'Techcombank'], ['970422', 'MB Bank'], ['970416', 'ACB'], ['970432', 'VPBank'],
    ['970423', 'TPBank'], ['970403', 'Sacombank'], ['970437', 'HDBank'], ['970441', 'VIB'],
    ['970443', 'SHB'], ['970426', 'MSB'], ['970448', 'OCB'], ['970440', 'SeABank'],
    ['970431', 'Eximbank'], ['970449', 'LPBank'],
  ];
  const BILL_ERR = {
    BAD_BIN: 'Mã ngân hàng (BIN) phải đúng 6 chữ số.',
    BAD_ACCOUNT_NO: 'Số tài khoản chỉ gồm 4–19 chữ số.',
    BAD_ACCOUNT_NAME: 'Tên tài khoản: IN HOA KHÔNG DẤU, đúng như trên app ngân hàng (2–50 ký tự).',
    BAD_BANK_NAME: 'Thiếu tên ngân hàng.',
    BAD_PRICE: 'Giá phải từ 1.000đ đến 100.000.000đ.',
    BAD_AMOUNT: 'Số tiền không hợp lệ — chỉ gõ số, ví dụ 499000.',
    ALREADY_PAID: 'Đơn này đã xác nhận rồi.',
    AMOUNT_SHORT: 'Số tiền thiếu so với đơn — ghi lý do vào ô ghi chú rồi bấm lại.',
    NOT_PENDING: 'Đơn không còn ở trạng thái chờ.',
  };
  const billErr = (err) => BILL_ERR[err && err.message] || adminErrText(err);
  const ORDER_STATUS = { pending: ['Đang chờ', 'warn'], paid: ['Đã trả', 'good'], cancelled: ['Đã huỷ', ''], expired: ['Quá 24 giờ', 'bad'] };

  function paintPlanChips() {
    for (const c of document.querySelectorAll('#pl-filters .chip')) {
      const on = c.dataset.f === pl.filter;
      c.classList.toggle('on', on);
      c.setAttribute('aria-pressed', String(on));
    }
  }

  function plKpi(value, label, filter, cls) {
    // Chỉ tô màu cảnh báo khi số > 0 (tránh số 0 màu đỏ gây báo động giả)
    const activeCls = Number(value || 0) > 0 ? (cls || '') : '';
    return el('button', {
      type: 'button',
      class: `kpi-sub-card pl-kpi ${activeCls}${pl.filter === filter ? ' on' : ''}`,
      'aria-pressed': String(pl.filter === filter),
      onclick: () => { pl.filter = filter; pl.offset = 0; state.loaders.plans(); },
    }, el('div', { class: 'v', text: fmtN(value) }), el('div', { class: 'k', text: label }));
  }

  function renderPlanRow(s) {
    const follow = s.next_follow_up
      ? el('span', { class: `badge ${s.next_follow_up <= vnToday() ? 'bad' : 'warn'}`, text: `Hẹn gọi ${fmtDay(s.next_follow_up)}` })
      : null;
    return el('article', { class: 'turn-card pl-card pl-card-split', 'data-store-id': s.id },
      el('div', { class: 'pl-card-main' },
        el('div', { class: 'st-name-line' },
          el('button', { type: 'button', class: 'st-name-btn', text: s.name || '(chưa đặt tên)', onclick: (ev) => window.QNStores.openStoreDetail(s, ev.currentTarget) }),
          s.store_code ? el('span', { class: 'badge code st-code-mini', text: s.store_code }) : null),
        el('div', { class: 'st-meta-line' },
          el('span', { text: `Chủ: ${s.owner_name || '—'}` }),
          s.owner_phone ? telLink(s.owner_phone) : null,
          el('span', { class: 'small muted', text: `Đơn 7N: ${fmtN(s.orders_7d)} · cuối ${ago(s.last_order_at)} · tạo ${fmtDay(s.created_at)}` })),
        s.last_note ? el('div', { class: 'small prof-pre pl-note', text: `Ghi chú: ${s.last_note}` }) : null),
      el('div', { class: 'pl-card-side' },
        el('div', { class: 'turn-badges pl-badges-end' }, ...planBadges(s), follow, s.is_test ? el('span', { class: 'badge bad', text: 'Quán thử' }) : null),
        el('div', { class: 'st-row-actions' },
          s.plan !== 'pro' ? el('button', { type: 'button', class: 'btn small primary-ghost', text: 'Gia hạn', onclick: () => window.QNStores.actExtendTrial(s) }) : null,
          el('button', { type: 'button', class: 'btn small', text: 'Đổi gói', onclick: () => window.QNStores.actSetPlan(s) }),
          el('button', { type: 'button', class: 'btn small', text: 'Ghi chú', onclick: () => window.QNStores.actAddNote(s) }),
          el('button', { type: 'button', class: 'btn small', text: 'Hồ sơ', onclick: (ev) => window.QNStores.openStoreDetail(s, ev.currentTarget) }))),
    );
  }

  function actMarkPaid(o) {
    openForm({
      title: `Xác nhận đã nhận tiền — ${o.code}`,
      desc: `${o.store_name || 'Quán'} · ${o.plan_name} · ${fmtMoney(o.amount_vnd)}. Chỉ bấm khi ĐÃ thấy tiền vào tài khoản công ty với nội dung ${o.code}. Gói Pro được cộng ${o.months} tháng ngay.`,
      fields: [
        { name: 'amount', label: 'Số tiền thực nhận', type: 'text', value: String(o.amount_vnd), hint: 'Ví dụ 499.000 — chỉ cần gõ số' },
        { name: 'note', label: 'Ghi chú (tuỳ chọn, vd mã giao dịch ngân hàng)', type: 'textarea', maxlength: 300 },
      ],
      okLabel: 'Xác nhận đã nhận tiền',
      onSubmit: async (v) => {
        const amount = parseVnd(v.amount);
        if (!Number.isInteger(amount) || amount <= 0) return BILL_ERR.BAD_AMOUNT;
        if (amount < o.amount_vnd && !v.note) return `Thiếu ${fmtMoney(o.amount_vnd - amount)} so với đơn. ${BILL_ERR.AMOUNT_SHORT}`;
        try { await rpc('admin_billing_mark_paid_v1', { p_order: o.id, p_amount_vnd: amount, p_note: nn(v.note) }); }
        catch (err) { return isAuthErr(err) ? null : billErr(err); }
        toast('Đã xác nhận, gói Pro đã gia hạn');
        window.QNStores.afterAdminChange();
        return null;
      },
    });
  }

  function actCancelOrder(o) {
    askConfirm(`Huỷ đơn ${o.code}?`, 'Chủ quán sẽ cần tạo đơn mới nếu muốn thanh toán. Chỉ huỷ khi chắc chắn chưa có tiền vào cho mã này.',
      'Huỷ đơn', async () => {
        try { await rpc('admin_billing_cancel_order_v1', { p_order: o.id }); toast('Đã huỷ đơn'); window.QNStores.afterAdminChange(); }
        catch (err) { if (!isAuthErr(err)) toast(billErr(err)); }
      });
  }

  function actSetBank(bank) {
    const known = bank && BANKS.some(([b]) => b === bank.bin);
    openForm({
      title: 'Tài khoản nhận tiền',
      desc: 'App vẽ mã VietQR theo tài khoản này. Tên tài khoản IN HOA KHÔNG DẤU, đúng như trên app ngân hàng.',
      fields: [
        {
          name: 'bank', label: 'Ngân hàng', type: 'select', value: bank ? (known ? bank.bin : 'other') : '970436',
          options: [...BANKS.map(([b, n]) => [b, `${n} (${b})`]), ['other', 'Ngân hàng khác…']],
          onChange: (val) => {
            for (const n of ['other_bin', 'other_name']) {
              const box = $('form-body').querySelector(`[data-field="${n}"]`);
              if (box) box.hidden = val !== 'other';
            }
          },
        },
        { name: 'other_bin', label: 'Mã BIN ngân hàng (6 số)', type: 'text', value: bank && !known ? bank.bin : '' },
        { name: 'other_name', label: 'Tên ngân hàng', type: 'text', value: bank && !known ? bank.bank_name : '' },
        { name: 'account_no', label: 'Số tài khoản', type: 'text', value: bank ? bank.account_no : '' },
        { name: 'account_name', label: 'Tên tài khoản', type: 'text', value: bank ? bank.account_name : '' },
      ],
      okLabel: 'Lưu tài khoản',
      onSubmit: async (v) => {
        const other = v.bank === 'other';
        const bin = other ? v.other_bin : v.bank;
        const name = other ? v.other_name : (BANKS.find(([b]) => b === v.bank) || [])[1];
        try { await rpc('admin_billing_set_bank_v1', { p_bin: bin, p_bank_name: name || '', p_account_no: v.account_no.replace(/\s/g, ''), p_account_name: v.account_name }); }
        catch (err) { return isAuthErr(err) ? null : billErr(err); }
        toast('Đã lưu tài khoản nhận tiền');
        window.QNStores.afterAdminChange();
        return null;
      },
    });
    if (known || !bank) {
      for (const n of ['other_bin', 'other_name']) {
        const box = $('form-body').querySelector(`[data-field="${n}"]`);
        if (box) box.hidden = true;
      }
    }
  }

  function actSetPrice(p) {
    openForm({
      title: `Giá ${p.name}`,
      desc: 'Đơn đang chờ giữ giá lúc tạo; giá mới áp cho đơn tạo sau khi lưu.',
      fields: [
        { name: 'price', label: 'Giá (đồng)', type: 'text', value: String(p.price_vnd), hint: 'Ví dụ 499.000' },
        { name: 'active', label: 'Đang bán', type: 'select', value: p.active ? 'yes' : 'no', options: [['yes', 'Đang bán'], ['no', 'Ngưng bán']] },
      ],
      okLabel: 'Lưu giá',
      onSubmit: async (v) => {
        const price = parseVnd(v.price);
        if (!Number.isInteger(price)) return BILL_ERR.BAD_PRICE;
        try { await rpc('admin_billing_set_plan_v1', { p_code: p.code, p_price_vnd: price, p_active: v.active === 'yes' }); }
        catch (err) { return isAuthErr(err) ? null : billErr(err); }
        toast('Đã lưu giá');
        window.QNStores.afterAdminChange();
        return null;
      },
    });
  }

  function renderOrderRow(o) {
    const [label, cls] = ORDER_STATUS[o.status] || [o.status, ''];
    const canPay = o.status !== 'paid';
    return el('div', { class: 'prof-row bl-order', 'data-store-id': o.store_id },
      el('div', {},
        el('div', { class: 'turn-badges' },
          el('span', { class: 'badge code', text: o.code }),
          el('span', { class: `badge ${cls}`, text: label }),
          o.paid_source === 'admin' ? el('span', { class: 'badge', text: 'xác nhận tay' }) : null),
        el('b', { text: `${o.store_name || 'Quán'} · ${o.plan_name} · ${fmtMoney(o.amount_vnd)}` }),
        el('div', { class: 'small muted', text: o.status === 'paid'
          ? `Đã trả ${fmtD(o.paid_at)} · nhận ${fmtMoney(o.paid_amount_vnd)}${o.paid_note ? ` · ${o.paid_note}` : ''}`
          : `Tạo ${fmtD(o.created_at)} · hết hạn ${fmtD(o.expires_at)}` })),
      canPay ? el('div', { class: 'prof-row-end' },
        el('button', { type: 'button', class: 'btn small primary', text: 'Đã nhận tiền', onclick: () => actMarkPaid(o) }),
        o.status === 'pending' ? el('button', { type: 'button', class: 'btn small', text: 'Huỷ', onclick: () => actCancelOrder(o) }) : null) : null,
    );
  }

  async function loadBilling() {
    const box = $('bl-section');
    let d;
    try {
      d = await rpc('admin_billing_overview_v1', { p_filter: bl.filter, p_search: bl.search || null, p_limit: 200, p_offset: 0 });
    } catch (err) {
      if (isAuthErr(err)) return;
      clear(box).append(errorBox('Không tải được phần thu phí.', () => loadBilling()));
      return;
    }
    const chips = el('div', { class: 'chips', role: 'group', 'aria-label': 'Lọc đơn thanh toán' },
      ...[['pending', `Đang chờ (${fmtN(d.pending_count)})`], ['paid', 'Đã trả'], ['all', 'Tất cả']].map(([f, t]) =>
        el('button', { type: 'button', class: `chip${bl.filter === f ? ' on' : ''}`, 'aria-pressed': String(bl.filter === f), text: t,
          onclick: () => { bl.filter = f; loadBilling(); } })));
    const search = el('input', { type: 'search', placeholder: 'Tìm mã đơn QN… hoặc tên quán', 'aria-label': 'Tìm đơn thanh toán' });
    search.value = bl.search;
    search.addEventListener('input', () => {
      clearTimeout(blTimer);
      blTimer = setTimeout(() => { bl.search = search.value.trim(); loadBilling().then(() => {
        const s2 = $('bl-section').querySelector('input[type="search"]');
        if (s2) { s2.focus(); s2.setSelectionRange(s2.value.length, s2.value.length); }
      }); }, 400);
    });
    const rows = d.rows || [];
    const bank = d.bank;
    clear(box).append(
      el('div', { class: 'card' },
        el('div', { class: 'card-head' },
          el('div', {},
            el('h3', { text: 'Thu phí — đơn thanh toán' }),
            el('p', { class: 'muted small', text: `Đơn thu phí 30 ngày qua: ${fmtN(d.paid_30d_count)} đơn · ${fmtMoney(d.paid_30d_vnd)} (đối soát thủ công).` }))),
        el('div', { class: 'toolbar-inputs bl-toolbar' }, chips, el('div', { class: 'search-box' }, search)),
        rows.length ? el('div', { class: 'prof-rows' }, rows.map(renderOrderRow))
          : el('p', { class: 'muted small', text: bl.filter === 'pending' ? 'Không có đơn nào đang chờ.' : 'Chưa có đơn.' })),
      el('div', { class: 'grid2 grid-align-start' },
        el('div', { class: 'card' },
          el('h3', { text: 'Bảng giá' }),
          el('div', { class: 'prof-rows ov-h-block' }, (d.plans || []).map((p) => el('div', { class: 'prof-row' },
            el('div', {}, el('b', { text: p.name }), el('div', { class: 'small muted', text: `${fmtMoney(p.price_vnd)}${p.active ? '' : ' · ngưng bán'}` })),
            el('button', { type: 'button', class: 'btn small', text: 'Sửa', onclick: () => actSetPrice(p) }))))),
        el('div', { class: 'card' },
          el('h3', { text: 'Tài khoản nhận tiền' }),
          bank
            ? el('div', { class: 'prof-rows ov-h-block' }, el('div', { class: 'prof-row' }, el('div', {},
              el('b', { text: `${bank.bank_name} · ${bank.account_no}` }),
              el('div', { class: 'small muted', text: bank.account_name }))))
            : el('p', { class: 'small muted ov-h-block', text: 'Chưa cấu hình — chủ quán chưa thanh toán được cho tới khi lưu tài khoản.' }),
          el('div', { class: 'review-actions' },
            el('button', { type: 'button', class: `btn ${bank ? '' : 'primary'}`, text: bank ? 'Sửa tài khoản' : 'Nhập tài khoản', onclick: () => actSetBank(bank) })))));
  }

  state.loaders.plans = async () => {
    paintPlanChips();
    const errBox = clear($('pl-error'));
    errBox.hidden = true;
    if (!pl.rows.length) showSkeletons($('pl-list'), 4, 'h-row');
    const inclTest = state.includeTest;
    try {
      const [o, d] = await Promise.all([
        rpc('admin_plan_overview_v1', { p_include_test: inclTest }),
        rpc('admin_plan_list_v1', { p_filter: pl.filter, p_search: pl.search || null, p_include_test: inclTest, p_limit: pl.limit, p_offset: pl.offset }),
      ]);
      clear($('pl-kpis')).append(
        plKpi(o.follow_ups_due, 'Cần gọi hôm nay', 'follow_up', 'bad'),
        plKpi(o.trial_ending, 'Sắp hết thử (≤ 3N)', 'trial_ending', 'warn'),
        plKpi(o.trial_expired, 'Đã hết dùng thử', 'trial_expired', 'bad'),
        plKpi(o.pro, 'Gói Pro', 'pro', 'info'),
        plKpi(Number(o.pro_ending) + Number(o.pro_expired), 'Pro sắp / hết', 'pro_due', 'warn'),
        plKpi(o.locked, 'Đang khoá', 'locked', 'bad'),
      );
      if (!plContactDirty) $('pl-contact').value = o.contact || '';
      pl.rows = d.rows || [];
      pl.total = Number(d.total || 0);
      $('pl-total').textContent = `${fmtN(pl.total)} quán · ghi nhận 30N: ${fmtMoney(o.revenue_vnd_30d)}`;
      const list = clear($('pl-list'));
      if (!pl.rows.length) list.append(emptyBox('Không có quán nào', 'Thử đổi bộ lọc hoặc từ khoá tìm kiếm.'));
      else list.append(...pl.rows.map(renderPlanRow));
      $('pl-page').textContent = pl.total ? `${fmtN(pl.offset + 1)}–${fmtN(Math.min(pl.offset + pl.limit, pl.total))} / ${fmtN(pl.total)}` : '0 / 0';
      $('pl-prev').disabled = pl.offset === 0;
      $('pl-next').disabled = pl.offset + pl.limit >= pl.total;
      await loadBilling();
    } catch (err) {
      if (isAuthErr(err)) return;
      clear($('pl-list'));
      errBox.hidden = false;
      errBox.append(errorBox('Không tải được danh sách gói.', () => state.loaders.plans()));
    }
  };

  function goPlans(filter, scrollToBilling) {
    pl.filter = filter;
    pl.offset = 0;
    pl.search = '';
    $('pl-search').value = '';
    if (scrollToBilling) bl.filter = 'pending';
    QN.showTab('plans');
    if (scrollToBilling) setTimeout(() => $('bl-section').scrollIntoView({ behavior: 'smooth', block: 'start' }), 300);
  }

  for (const c of document.querySelectorAll('#pl-filters .chip')) {
    c.addEventListener('click', () => { pl.filter = c.dataset.f; pl.offset = 0; state.loaders.plans(); });
  }
  $('pl-search').addEventListener('input', () => {
    clearTimeout(plTimer);
    plTimer = setTimeout(() => { pl.search = $('pl-search').value.trim(); pl.offset = 0; state.loaders.plans(); }, 350);
  });
  $('pl-refresh').addEventListener('click', () => state.loaders.plans());
  $('pl-prev').addEventListener('click', () => { pl.offset = Math.max(0, pl.offset - pl.limit); state.loaders.plans(); });
  $('pl-next').addEventListener('click', () => { pl.offset += pl.limit; state.loaders.plans(); });
  $('pl-contact').addEventListener('input', () => { plContactDirty = true; });
  $('pl-contact-save').addEventListener('click', async () => {
    const btn = $('pl-contact-save');
    btn.disabled = true;
    try {
      await rpc('admin_platform_setting_set_v1', { p_key: 'plan_contact', p_value: $('pl-contact').value.trim() });
      plContactDirty = false;
      toast('Đã lưu câu liên hệ');
    } catch (err) { if (!isAuthErr(err)) toast(adminErrText(err)); }
    finally { btn.disabled = false; }
  });

  // ── TAB HỖ TRỢ CHỦ QUÁN ─────────────────────────────────────────────────────
  const sp = { status: 'open', kind: 'all', q: '', ticketQ: '', offset: 0, limit: 30, rows: [], total: 0 };
  const SUPPORT_KIND = { bug: ['Báo lỗi', 'info'], forgot_password: ['Quên mật khẩu', 'warn'], other: ['Khác', ''] };
  const SUPPORT_STATUS = { open: ['Mới', 'bad'], in_progress: ['Đang xử lý', 'warn'], done: ['Xong', 'good'] };
  const SUPPORT_ERR = {
    CHECKS_REQUIRED: 'Phải làm và tick đủ 3 bước xác minh.',
    REASON_REQUIRED: 'Ghi lý do (5–500 ký tự).',
    QUERY_TOO_SHORT: 'Gõ ít nhất 3 ký tự (số điện thoại hoặc tên).',
    TOO_MANY: 'Đã cấp quá nhiều mật khẩu tạm trong 1 giờ — thử lại sau.',
    BAD_STATUS: 'Trạng thái không hợp lệ.',
  };
  const supportErr = (err) => SUPPORT_ERR[err && err.message] || adminErrText(err);
  const PW_KIND = { bcrypt: 'Mật khẩu an toàn (bcrypt)', legacy: 'Mật khẩu kiểu cũ', none: 'Chưa có mật khẩu' };

  function supportChipGroup(title, values, cur, onPick) {
    return el('div', { class: 'sp-filter-row' },
      el('span', { class: 'sp-filter-lbl small muted', text: title }),
      el('div', { class: 'chips', role: 'group', 'aria-label': title },
        ...values.map(([v, t]) => el('button', {
          type: 'button', class: `chip${cur === v ? ' on' : ''}`, 'aria-pressed': String(cur === v),
          text: t, onclick: () => onPick(v),
        }))));
  }

  function actSupportStatus(r, status) {
    openForm({
      title: status === 'done' ? 'Đánh dấu đã xử lý xong' : 'Chuyển sang đang xử lý',
      fields: [{ name: 'note', label: 'Ghi chú xử lý (tuỳ chọn)', type: 'textarea', maxlength: 1000, value: r.admin_note || '' }],
      okLabel: 'Lưu',
      onSubmit: async (v) => {
        try { await rpc('admin_support_update_v1', { p_id: r.id, p_status: status, p_note: nn(v.note) }); }
        catch (err) { return isAuthErr(err) ? null : supportErr(err); }
        toast('Đã cập nhật yêu cầu');
        setLastReload(state.loaders.support());
        QN.refreshSidebarBadges();
        return null;
      },
    });
  }

  function renderSupportRow(r) {
    const [kl, kc] = SUPPORT_KIND[r.kind] || [r.kind, ''];
    const [sl, sc] = SUPPORT_STATUS[r.status] || [r.status, ''];
    return el('article', { class: 'turn-card pl-card pl-card-split', 'data-report-id': r.id },
      el('div', { class: 'pl-card-main' },
        el('div', { class: 'turn-badges' },
          el('span', { class: `badge ${kc}`, text: kl }),
          el('span', { class: `badge ${sc}`, text: sl }),
          el('span', { class: 'small muted', text: `${fmtD(r.created_at)}${r.app_version ? ` · app ${r.app_version}` : ''}${r.os ? ` · ${r.os}` : ''}` })),
        el('div', { class: 'st-meta-line' },
          el('b', { text: r.user_name || '(không rõ người gửi)' }),
          r.user_phone ? telLink(r.user_phone) : null,
          r.store_name ? el('span', { class: 'small muted', text: `${r.store_name}${r.store_code ? ` (${r.store_code})` : ''}` }) : null),
        el('div', { class: 'prof-pre', text: r.description || '' }),
        r.admin_note ? el('div', { class: 'small muted prof-pre', text: `Ghi chú xử lý: ${r.admin_note}` }) : null),
      el('div', { class: 'pl-card-side' },
        el('div', { class: 'st-row-actions' },
          r.user_id ? el('button', { type: 'button', class: 'btn small primary-ghost', text: 'Mở tài khoản', onclick: (ev) => openAccount(r.user_id, ev.currentTarget, r.id) }) : null,
          r.store_id ? el('button', { type: 'button', class: 'btn small', text: 'Hồ sơ quán', onclick: (ev) => window.QNStores.openStoreDetail({ id: r.store_id, name: r.store_name }, ev.currentTarget) }) : null,
          r.status !== 'in_progress' && r.status !== 'done'
            ? el('button', { type: 'button', class: 'btn small', text: 'Đang xử lý', onclick: () => actSupportStatus(r, 'in_progress') }) : null,
          r.status !== 'done' ? el('button', { type: 'button', class: 'btn small', text: 'Xong', onclick: () => actSupportStatus(r, 'done') }) : null)),
    );
  }

  function renderSupportListFiltered() {
    const list = clear($('sp-list'));
    const q = sp.ticketQ.toLowerCase();
    const rows = q
      ? sp.rows.filter((r) => [r.description, r.user_name, r.user_phone, r.store_name, r.store_code, r.admin_note].some((x) => String(x || '').toLowerCase().includes(q)))
      : sp.rows;
    list.append(...(rows.length ? rows.map(renderSupportRow)
      : [emptyBox('Không có yêu cầu nào', sp.status === 'open' ? 'Chưa có phản hồi mới từ app.' : 'Thử đổi bộ lọc hoặc từ khoá.')]));
  }

  function renderAccountRow(a, reportId) {
    return el('div', { class: 'prof-row' },
      el('div', {},
        el('b', { text: a.name || '(chưa đặt tên)' }),
        el('div', { class: 'small muted', text: `${a.phone || '—'} · ${(a.stores || []).map((s) => `${s.name}${s.is_owner ? ' (chủ)' : ''}`).join(', ') || 'chưa thuộc quán nào'}` })),
      el('button', { type: 'button', class: 'btn small', text: 'Hỗ trợ', onclick: (ev) => openAccount(a.id, ev.currentTarget, reportId) }),
    );
  }

  async function openAccount(userId, triggerEl, reportId, keep) {
    state.activeTurnShortcut = null;
    state.profileStoreId = null;
    state.accountOpenId = userId;
    if (!keep) {
      const sk = el('div', { class: 'kv-grid' });
      showSkeletons(sk, 4, 'h-row');
      openDrawerPanel('Tài khoản', [sk], triggerEl);
    }
    let d;
    try { d = await rpc('admin_account_detail_v1', { p_user: userId }); }
    catch (err) {
      if (isAuthErr(err) || state.accountOpenId !== userId || $('drawer').hidden) return;
      clear($('drawer-body')).append(errorBox('Không tải được tài khoản.', () => openAccount(userId, null, reportId, true)));
      return;
    }
    if (state.accountOpenId !== userId || $('drawer').hidden) return;
    const a = d.account;
    $('drawer-title').textContent = a.name || 'Tài khoản';
    const support = a.support || [];
    clear($('drawer-body')).append(
      el('div', { class: 'card prof-owner' },
        el('div', { class: 'prof-owner-row' },
          el('div', {}, el('span', { class: 'muted small', text: 'Tài khoản' }), el('b', { class: 'prof-owner-name', text: a.name || '—' })),
          el('div', { class: 'prof-owner-phone' }, a.phone ? telLink(a.phone) : el('span', { class: 'muted', text: 'Không có SĐT' }))),
        el('div', { class: 'small muted', text: `Tạo ${fmtDay(a.created_at)} · đăng nhập gần nhất ${a.last_login ? fmtD(a.last_login) : 'chưa rõ'}` }),
        el('div', { class: 'turn-badges' },
          el('span', { class: `badge ${a.password_kind === 'bcrypt' ? 'good' : 'warn'}`, text: PW_KIND[a.password_kind] || a.password_kind }),
          el('span', { class: 'badge', text: a.has_quick_pin ? 'Có PIN nhanh' : 'Không có PIN nhanh' }))),
      el('div', { class: 'review-actions prof-actions' },
        el('button', { type: 'button', class: 'btn danger', text: 'Cấp mật khẩu tạm', onclick: () => actTempPassword(a, reportId) }),
        a.has_quick_pin ? el('button', { type: 'button', class: 'btn', text: 'Xoá PIN nhanh', onclick: () => actClearPin(a) }) : null),
      section(`Các quán (${(a.stores || []).length})`, true,
        el('div', { class: 'prof-rows' }, (a.stores || []).length ? a.stores.map((s) => el('div', { class: 'prof-row', 'data-store-id': s.id },
          el('div', {}, el('b', { text: s.name || '—' }),
            el('div', { class: 'small muted', text: `${s.code || ''} · ${s.is_owner ? 'Chủ quán' : (s.role || '—')}${s.status === 'locked' ? ' · đang khoá' : ''}` })),
          el('button', { type: 'button', class: 'btn small', text: 'Hồ sơ quán', onclick: (ev) => window.QNStores.openStoreDetail({ id: s.id, name: s.name }, ev.currentTarget) }),
        )) : el('p', { class: 'muted small', text: 'Không thuộc quán nào.' }))),
      section(`Lịch sử hỗ trợ (${support.length})`, support.length > 0,
        support.length ? el('div', { class: 'timeline' }, support.map((x) => el('div', { class: 'tl-item' },
          el('div', { class: 'tl-meta' }, el('span', { text: fmtD(x.created_at) }), el('span', { text: x.admin || '' })),
          el('div', { class: 'tl-title', text: QN.ACTION_NAMES[x.action] || x.action }),
          el('div', { class: 'tl-detail prof-pre', text: x.reason || '' }))))
          : el('p', { class: 'muted small', text: 'Chưa có.' })),
    );
  }

  function actTempPassword(a, reportId) {
    openForm({
      title: `Cấp mật khẩu tạm — ${a.name || 'tài khoản'}`,
      desc: 'Mật khẩu cũ hết dùng ngay. Máy tạo mật khẩu tạm, hiện MỘT LẦN để đọc cho người dùng (dùng được 24 giờ, bắt đổi ngay khi đăng nhập). Xác minh đủ 3 bước:',
      fields: [
        { name: 'callback', type: 'checkbox', label: `Đã GỌI LẠI đúng số đăng ký ${a.phone || ''} (không gọi số khác người đó đưa)` },
        { name: 'store_info', type: 'checkbox', label: 'Người nghe nói đúng tên quán + mã quán' },
        { name: 'secret', type: 'checkbox', label: 'Trả lời đúng 1 câu chỉ chủ quán biết (món bán chạy, số nhân viên, đơn gần nhất…)' },
        { name: 'reason', label: 'Lý do (bắt buộc)', type: 'textarea', maxlength: 500 },
      ],
      okLabel: 'Tạo mật khẩu tạm',
      danger: true,
      onSubmit: async (v) => {
        if (!v.callback || !v.store_info || !v.secret) return SUPPORT_ERR.CHECKS_REQUIRED;
        if (v.reason.length < 5) return SUPPORT_ERR.REASON_REQUIRED;
        let r;
        try {
          r = await rpc('admin_account_reset_password_v1', {
            p_user: a.id, p_reason: v.reason,
            p_checks: { callback: true, store_info: true, secret: true }, p_report: reportId || null,
          });
        } catch (err) { return isAuthErr(err) ? null : supportErr(err); }
        setTimeout(() => showTempPassword(a, r.temp_password, r.expires_at), 0);
        if (state.accountOpenId === a.id && !$('drawer').hidden) openAccount(a.id, null, reportId, true);
        if (state.activeTab === 'support') setLastReload(state.loaders.support());
        return null;
      },
    });
  }

  function showTempPassword(a, pw, expiresAt) {
    openForm({
      title: 'Mật khẩu tạm — chỉ hiện một lần',
      desc: `Đọc cho ${a.name || 'người dùng'} (${a.phone || ''}). Hiệu lực tới ${expiresAt ? fmtD(expiresAt) : '24 giờ nữa'}; đăng nhập xong app sẽ bắt đặt mật khẩu mới ngay.`,
      fields: [],
      extra: [
        el('div', { class: 'temp-pw', text: pw }),
        el('div', { class: 'small muted', text: `Đọc theo nhóm: ${pw.slice(0, 5)} - ${pw.slice(5)} (chữ IN HOA, không có O / I / L / 0 / 1)` }),
      ],
      okLabel: 'Đã đọc xong',
      sticky: true,
      onSubmit: async () => null,
    });
  }

  function actClearPin(a) {
    openForm({
      title: `Xoá PIN nhanh — ${a.name || 'tài khoản'}`,
      desc: 'Người dùng sẽ tự đặt PIN nhanh mới trong app.',
      fields: [{ name: 'reason', label: 'Lý do (bắt buộc)', type: 'textarea', maxlength: 500 }],
      okLabel: 'Xoá PIN nhanh',
      onSubmit: async (v) => {
        if (v.reason.length < 5) return SUPPORT_ERR.REASON_REQUIRED;
        try { await rpc('admin_account_clear_pin_v1', { p_user: a.id, p_reason: v.reason }); }
        catch (err) { return isAuthErr(err) ? null : supportErr(err); }
        toast('Đã xoá PIN nhanh');
        if (state.accountOpenId === a.id && !$('drawer').hidden) setLastReload(openAccount(a.id, null, null, true));
        return null;
      },
    });
  }

  async function openAccountByPhone(phone, triggerEl) {
    try {
      const d = await rpc('admin_account_search_v1', { p_q: phone });
      const rows = (d.rows || []).filter((a) => String(a.phone || '').replace(/\D/g, '').slice(-9) === String(phone).replace(/\D/g, '').slice(-9));
      if (rows.length === 1) openAccount(rows[0].id, triggerEl, null);
      else toast('Không xác định được tài khoản — tra ở tab Hỗ trợ');
    } catch (err) { if (!isAuthErr(err)) toast(supportErr(err)); }
  }

  async function searchAccounts() {
    const box = $('sp-accounts');
    const q = $('sp-search').value.trim();
    sp.q = q;
    if (q.length < 3) { clear(box).append(el('p', { class: 'muted small', text: SUPPORT_ERR.QUERY_TOO_SHORT })); return; }
    clear(box).append(el('p', { class: 'muted small', text: 'Đang tìm…' }));
    try {
      const d = await rpc('admin_account_search_v1', { p_q: q });
      const rows = d.rows || [];
      clear(box).append(rows.length ? el('div', { class: 'prof-rows' }, rows.map((a) => renderAccountRow(a, null)))
        : el('p', { class: 'muted small', text: 'Không tìm thấy tài khoản nào.' }));
    } catch (err) { if (!isAuthErr(err)) clear(box).append(el('p', { class: 'small', text: supportErr(err) })); }
  }

  state.loaders.support = async () => {
    const list = $('sp-list');
    if (!list.childElementCount) showSkeletons(list, 3, 'h-row');
    let d;
    try { d = await rpc('admin_support_list_v1', { p_status: sp.status, p_kind: sp.kind, p_limit: sp.limit, p_offset: sp.offset }); }
    catch (err) {
      if (isAuthErr(err)) return;
      clear(list).append(errorBox('Không tải được yêu cầu hỗ trợ.', () => state.loaders.support()));
      return;
    }
    const c = d.counts || {};
    QN.setNavBadge('nav-badge-support', Number(c.open || 0) + Number(c.in_progress || 0));
    clear($('sp-filters')).append(
      supportChipGroup('Trạng thái:', [
        ['open', `Mới (${fmtN(c.open || 0)})`],
        ['in_progress', `Đang xử lý (${fmtN(c.in_progress || 0)})`],
        ['done', 'Xong'],
        ['all', 'Tất cả'],
      ], sp.status, (v) => { sp.status = v; sp.offset = 0; state.loaders.support(); }),
      supportChipGroup('Phân loại:', [
        ['all', 'Mọi loại'],
        ['forgot_password', 'Quên mật khẩu'],
        ['bug', 'Báo lỗi'],
        ['other', 'Khác'],
      ], sp.kind, (v) => { sp.kind = v; sp.offset = 0; state.loaders.support(); }),
    );
    sp.rows = d.rows || [];
    sp.total = Number(d.total ?? sp.rows.length);
    renderSupportListFiltered();
    $('sp-page').textContent = sp.total ? `${fmtN(sp.offset + 1)}–${fmtN(Math.min(sp.offset + sp.limit, sp.total))} / ${fmtN(sp.total)}` : '0 / 0';
    $('sp-prev').disabled = sp.offset === 0;
    $('sp-next').disabled = sp.offset + sp.limit >= sp.total;
  };

  $('sp-search-btn').addEventListener('click', searchAccounts);
  $('sp-search').addEventListener('keydown', (e) => { if (e.key === 'Enter') { e.preventDefault(); searchAccounts(); } });
  $('sp-ticket-q').addEventListener('input', () => { sp.ticketQ = $('sp-ticket-q').value.trim(); renderSupportListFiltered(); });
  $('sp-refresh').addEventListener('click', () => state.loaders.support());
  $('sp-prev').addEventListener('click', () => { sp.offset = Math.max(0, sp.offset - sp.limit); state.loaders.support(); });
  $('sp-next').addEventListener('click', () => { sp.offset += sp.limit; state.loaders.support(); });

  state.logoutHooks.push(() => {
    pl.rows = []; pl.total = 0; pl.offset = 0; plContactDirty = false;
    bl.filter = 'pending'; bl.search = '';
    sp.status = 'open'; sp.kind = 'all'; sp.q = ''; sp.ticketQ = ''; sp.offset = 0; sp.rows = [];
  });

  window.QNPlans = { goPlans };
  window.QNSupport = {
    openAccount, openAccountByPhone,
    jumpStatus: (status) => { sp.status = status; sp.kind = 'all'; sp.offset = 0; QN.showTab('support'); },
  };
}());
