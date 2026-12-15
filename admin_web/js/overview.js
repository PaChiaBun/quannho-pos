// Tab 1: Tổng quan — 3 phân khu (Điều hành hôm nay · Tăng trưởng & Giữ chân · Sức khỏe & Phiên bản).
'use strict';

(function () {
  const QN = window.QNAdmin;
  const CH = window.QNCharts;
  const { $, el, clear, fmtN, fmtMoney, fmtMoneyShort, fmtPct, fmtShortDay, fmtDay, fmtD, ago,
          pad2, rpc, toast, emptyBox, errorBox, showSkeletons, askConfirm, isAuthErr,
          openDrawerPanel, setNavBadge, SOURCE_LABELS, PLATFORM_LABELS, state } = QN;

  let ovSub = 'ops';
  let ovRevPts = [];
  let ovRevMode = 'rev';
  let ovRevDays = 30;
  let ovRevCap = true;
  let ovSuggest = [];
  let ovGrowth = null;
  let ovExtraGen = 0;
  let ovGrowthGen = 0;
  let ovCareGen = 0;
  let ovHealthGen = 0;
  let ovLastOverview = null;
  let ovLastHealth = null;

  function weekDaysSoFar(weekStart) {
    const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(weekStart || ''));
    if (!m) return 1;
    const start = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
    return Math.min(7, Math.max(1, Math.floor((Date.now() - start.getTime()) / 86400000) + 1));
  }

  function kpiDelta(cur, prev, vsText) {
    cur = Number(cur || 0); prev = Number(prev || 0);
    if (prev <= 0) return el('span', { class: 'muted', text: cur > 0 ? 'Kỳ trước 0' : 'Chưa có đơn' });
    if (cur === prev) return el('span', { class: 'muted', text: `Bằng ${vsText.replace(/^so với /, '')}` });
    const raw = ((cur - prev) / prev) * 100;
    const pct = Math.round(Math.abs(raw));
    return el('span', {},
      el('span', { class: `ov-delta ${raw > 0 ? 'up' : 'down'}`, text: `${raw > 0 ? '▲' : '▼'} ${pct < 1 ? '<1' : fmtN(pct)}%` }),
      el('span', { class: 'muted', text: ` ${vsText}` }),
    );
  }

  function fillKpi(id, label, value, foot, spark) {
    clear($(id)).append(...[
      el('div', { class: 'ov-kpi-label', text: label }),
      el('div', { class: 'ov-kpi-val', text: value }),
      el('div', { class: 'ov-kpi-foot small' }, foot),
      spark,
    ].filter(Boolean));
  }

  function setOverviewSub(sub, skipHash) {
    if (!['ops', 'growth', 'health'].includes(sub)) sub = 'ops';
    ovSub = sub;
    for (const b of document.querySelectorAll('#ov-subtabs .subtab')) {
      const on = b.dataset.sub === sub;
      b.classList.toggle('on', on);
      b.setAttribute('aria-selected', String(on));
    }
    for (const k of ['ops', 'growth', 'health']) {
      $(`ov-pane-${k}`).hidden = k !== sub;
    }
    if (!skipHash && state.activeTab === 'overview') {
      QN.syncUrlHash('overview', sub === 'ops' ? {} : { sub });
    }
    // Vẽ lại biểu đồ khi phân khu mới hiện ra để lấy đúng chiều rộng thực
    window.requestAnimationFrame(() => {
      if (sub === 'ops' && ovRevPts.length) drawRevChart();
      if (sub === 'growth' && ovLastOverview) drawGrowthCharts(ovLastOverview);
      if (sub === 'health' && ovLastHealth) drawHealthChart(ovLastHealth);
    });
  }

  function drawRevChart() {
    const byRev = ovRevMode === 'rev';
    const pts = ovRevPts.slice(-ovRevDays).map((p) => ({ ...p, n: byRev ? p.revenue : p.orders }));
    CH.renderChart($('ov-rev-chart'), $('ov-rev-meta'), pts, {
      capOutlier: ovRevCap,
      axisFmt: byRev ? fmtMoneyShort : fmtN,
      ariaLabel: `Biểu đồ ${byRev ? 'doanh số' : 'số đơn'} toàn hệ thống theo ngày trong ${ovRevDays} ngày qua`,
      xAxisLabel: (p, isLast) => (isLast ? 'Hôm nay' : fmtShortDay(p.day)),
      tooltipLabel: (p, isLast) => (isLast ? 'Hôm nay' : `Ngày ${fmtShortDay(p.day)}`),
      valueText: (p) => `${fmtMoney(p.revenue)} · ${fmtN(p.orders)} đơn`,
      summaryText: (sum, last) => (byRev ? `Tổng ${ovRevDays}N: ${fmtMoneyShort(sum)} · hôm nay ${fmtMoneyShort(last)}` : `Tổng ${ovRevDays}N: ${fmtN(sum)} đơn · hôm nay ${fmtN(last)}`),
      emptyNode: () => emptyBox('Chưa có doanh số', `Chưa quán nào bán trong ${ovRevDays} ngày qua.`),
    });
  }

  function drawGrowthCharts(d) {
    const weeks = d.active_by_week || [];
    CH.renderChart($('ov-new-chart'), $('ov-new-meta'), d.new_by_day || [], {
      capOutlier: true,
      ariaLabel: 'Biểu đồ số quán mới theo ngày trong 60 ngày qua',
      xAxisLabel: (p, isLast) => (isLast ? 'Hôm nay' : fmtShortDay(p.day)),
      tooltipLabel: (p, isLast) => (isLast ? `Hôm nay ${fmtShortDay(p.day)}` : `Ngày ${fmtShortDay(p.day)}`),
      summaryText: (sum, last) => `Tổng ${fmtN(sum)} quán · hôm nay +${fmtN(last)}`,
    });
    CH.renderChart($('ov-week-chart'), $('ov-week-meta'), weeks, {
      lastCls: 'partial',
      ariaLabel: 'Biểu đồ số quán có đơn theo tuần trong 12 tuần qua',
      xAxisLabel: (p, isLast) => (isLast ? 'Tuần này' : fmtShortDay(p.week_start)),
      tooltipLabel: (p, isLast) => (isLast ? `Tuần này (mới ${weekDaysSoFar(p.week_start)} ngày)` : `Tuần ${fmtShortDay(p.week_start)}`),
      summaryText: (sum, last, len) => `Trung bình ${fmtN(Math.round((sum - last) / Math.max(1, len - 1)))} quán/tuần · tuần này ${fmtN(last)}`,
    });
  }

  function drawHealthChart(h) {
    CH.renderChart($('ov-h-chart'), $('ov-h-meta'), (h.days || []).map((d) => ({ day: d.day, n: d.devices, stores: d.stores })), {
      ariaLabel: 'Biểu đồ số máy mở app theo ngày trong 30 ngày qua',
      xAxisLabel: (p, isLast) => (isLast ? 'Hôm nay' : fmtShortDay(p.day)),
      tooltipLabel: (p, isLast) => `${isLast ? 'Hôm nay' : `Ngày ${fmtShortDay(p.day)}`} · ${fmtN(p.stores)} quán`,
      valueText: (p) => `${fmtN(p.n)} máy`,
      emptyNode: () => emptyBox('Chưa có máy nào báo nhịp', 'Số liệu xuất hiện khi máy cập nhật lên bản app có nhịp.'),
      summaryText: (sum, last) => `Hôm nay ${fmtN(last)} máy mở app`,
    });
  }

  function renderFunnel(d) {
    const total = Number(d.total || 0);
    const never = Number(d.never_sold || 0);
    const everSold = Math.max(0, total - never);
    const act30 = Number(d.active_30d || 0);
    const act7 = Number(d.active_7d || 0);
    const steps = [
      { name: 'Đã tạo quán', count: total, note: `${fmtN(d.new_30d)} quán mới trong 30 ngày` },
      { name: 'Đã từng bán', count: everSold, prev: total, note: `${fmtN(never)} quán chưa bán đơn nào`, filter: 'never', link: 'Xem quán chưa bán' },
      { name: 'Còn bán trong 30 ngày', count: act30, prev: everSold, note: `${fmtN(d.sleeping)} quán đang ngủ`, filter: 'sleeping', link: 'Xem quán ngủ' },
      { name: 'Tích cực 7 ngày', count: act7, prev: act30, note: `${fmtPct(act7, total)} tổng số quán`, filter: 'active', link: 'Xem quán tích cực' },
    ];
    clear($('ov-funnel')).append(...steps.map((s) => el('div', { class: 'ov-step' },
      el('div', { class: 'ov-step-name small', text: s.name }),
      el('div', { class: 'ov-step-val' },
        el('span', { text: fmtN(s.count) }),
        s.prev !== undefined ? el('span', { class: 'ov-step-pct', text: fmtPct(s.count, s.prev) }) : null,
      ),
      CH.hBar(total > 0 ? s.count / total : 0),
      el('div', { class: 'ov-step-note small muted', text: s.note }),
      s.filter ? el('button', {
        type: 'button', class: 'link small ov-step-link', text: `${s.link}\u00a0›`,
        onclick: () => window.QNStores.jumpFiltered({ filter: s.filter }),
      }) : null,
    )));
  }

  function paintUsage() {
    const box = $('ov-usage');
    if (!box || !ovGrowth) return;
    const u = ovGrowth.usage || {};
    const lim = (ovGrowth.thresholds || {}).real_use_7d;
    box.textContent = `${fmtN(u.real_use_7d)} dùng thật (≥ ${fmtN(lim)} đơn/7N) · ${fmtN(u.customers)} khách (${fmtN(u.multi_store_customers)} đa quán)`;
  }

  function renderMoney(m) {
    const money = (n) => (Number(n) ? fmtMoneyShort(n) : '0 đ');
    fillKpi('ov-m-mrr', 'Doanh thu định kỳ (MRR)', money(m.mrr_vnd),
      el('span', { class: 'muted', text: [
        Number(m.paying_stores) ? `${fmtN(m.paying_stores)} quán trả qua đơn` : 'Chưa có quán trả qua đơn',
        Number(m.manual_paid_stores) ? `${fmtN(m.manual_paid_stores)} ghi tay chưa tính` : '',
      ].filter(Boolean).join(' · ') }));
    fillKpi('ov-m-cash', 'Thực thu 30 ngày', money(m.cash_30d_vnd),
      el('span', { class: 'muted', text: `${fmtN(m.first_paid_30d)} trả lần đầu · ${fmtN(m.renewed_30d)} gia hạn tiếp` }));
    fillKpi('ov-m-lapsed', 'Từng trả phí đã hết hạn', fmtN(m.pro_lapsed),
      el('span', { class: 'muted', text: `${fmtN(m.comp_stores)} tặng · ${fmtN(m.lifetime_stores)} Pro không thời hạn` }));
    fillKpi('ov-m-trial', 'Sắp hết thử (30N tới)', fmtN(m.trial_ending_30d),
      el('span', { class: 'muted', text: `${fmtN(m.self_extend_30d)} lần tự gia hạn 30 ngày qua` }));
  }

  function cohortStep(label, n, of) {
    const lvl = CH.cohortHeatLevel(n, of);
    const box = el('td', { 'data-label': label, class: `num-col coh-cell${lvl ? ` coh-h${lvl}` : ''}` });
    if (n === null || n === undefined) box.append(el('span', { class: 'small muted', text: 'chưa đủ ngày' }));
    else box.append(el('div', { class: 'num coh-pct', text: fmtPct(n, of) }), el('div', { class: 'small muted num', text: `${fmtN(n)}/${fmtN(of)}` }));
    return box;
  }

  function renderCohorts(rows, lim) {
    const list = rows.filter((c) => Number(c.created) > 0).reverse();
    const box = clear($('ov-cohorts'));
    if (!list.length) { box.append(emptyBox('Chưa có quán mới', 'Chưa có quán nào tạo trong 12 tháng qua.')); return; }
    const heads = ['Có món', 'Có đơn 7N đầu', `Đạt ${fmtN(lim)} đơn / 30N`, 'Còn bán ngày 31–60'];
    box.append(el('table', { class: 'ov-coh' },
      el('thead', {}, el('tr', {},
        el('th', { scope: 'col', text: 'Tháng tạo' }),
        el('th', { scope: 'col', class: 'num-col', text: 'Quán tạo' }),
        ...heads.map((h) => el('th', { scope: 'col', class: 'num-col', text: h })))),
      el('tbody', {}, ...list.map((c) => {
        const [y, mo] = String(c.month).split('-');
        return el('tr', {},
          el('th', { scope: 'row', class: 'ov-coh-month', text: `${Number(mo)}/${y}` }),
          el('td', { 'data-label': 'Quán tạo', class: 'num-col num', text: fmtN(c.created) }),
          cohortStep(heads[0], c.has_menu, c.created),
          cohortStep(heads[1], c.first_order_7d, c.mature_7d),
          cohortStep(heads[2], c.real_use_30d, c.mature_30d),
          cohortStep(heads[3], c.retained_60d, c.mature_60d));
      })),
    ));
  }

  async function loadGrowth(includeTest) {
    const gen = ++ovGrowthGen;
    clear($('ov-m-error'));
    if (!$('ov-m-mrr').children.length) {
      for (const id of ['ov-m-mrr', 'ov-m-cash', 'ov-m-lapsed', 'ov-m-trial']) showSkeletons($(id), 1, 'h-kpi');
      showSkeletons($('ov-cohorts'), 3, 'h-row');
    }
    let g;
    try {
      g = await rpc('admin_growth_v1', { p_include_test: includeTest });
      if (gen !== ovGrowthGen) return;
    } catch (err) {
      if (isAuthErr(err) || gen !== ovGrowthGen) return;
      ovGrowth = null;
      for (const id of ['ov-m-mrr', 'ov-m-cash', 'ov-m-lapsed', 'ov-m-trial', 'ov-cohorts']) clear($(id));
      const usage = $('ov-usage'); if (usage) usage.textContent = '';
      $('ov-m-error').append(errorBox('Không tải được số tiền / lứa quán.', () => loadGrowth(includeTest)));
      return;
    }
    ovGrowth = g;
    renderMoney(g.money || {});
    renderCohorts(g.cohorts || [], (g.thresholds || {}).real_use_30d);
    paintUsage();
  }

  function careActions(r) {
    return el('td', { 'data-label': '', class: 'ov-td-act' },
      r.owner_phone ? el('a', { class: 'btn small', href: `tel:${String(r.owner_phone).replace(/[^+\d]/g, '')}`, text: 'Gọi' }) : null,
      el('button', { type: 'button', class: 'btn small', text: 'Hồ sơ', onclick: (ev) => window.QNStores.openStoreDetail(r, ev.currentTarget) }));
  }

  function careOwner(r) {
    return el('td', { 'data-label': 'Chủ quán' },
      el('div', { text: r.owner_name || '—' }),
      r.owner_phone ? el('div', { class: 'small muted num', text: r.owner_phone }) : null);
  }

  function careTable(heads, rows) {
    return el('table', { class: 'ov-table' },
      el('thead', {}, el('tr', {}, ...heads.map((h) => el('th', { scope: 'col', text: h })),
        el('th', { scope: 'col' }, el('span', { class: 'ov-sr', text: 'Thao tác' })))),
      el('tbody', {}, ...rows));
  }

  async function loadCare(includeTest) {
    const gen = ++ovCareGen;
    clear($('ov-care-error'));
    if (!$('ov-care-down').children.length) showSkeletons($('ov-care-down'), 2, 'h-row');
    let c;
    try {
      c = await rpc('admin_care_v1', { p_include_test: includeTest });
      if (gen !== ovCareGen) return;
    } catch (err) {
      if (isAuthErr(err) || gen !== ovCareGen) return;
      for (const id of ['ov-conc', 'ov-care-down', 'ov-care-new', 'ov-care-down-count', 'ov-care-new-count']) clear($(id));
      $('ov-care-error').append(errorBox('Không tải được danh sách quán cần gọi.', () => loadCare(includeTest)));
      return;
    }
    const co = c.concentration || {};
    $('ov-conc').textContent = Number(co.stores)
      ? `Quán lớn nhất chiếm ${fmtN(co.top1_pct)}% doanh số 30 ngày, 3 quán lớn nhất chiếm ${fmtN(co.top3_pct)}%, trên ${fmtN(co.stores)} quán có doanh số.`
      : '';
    const down = c.declining || { total: 0, rows: [] };
    $('ov-care-down-count').textContent = down.total ? fmtN(down.total) : '';
    clear($('ov-care-down')).append((down.rows || []).length
      ? careTable(['Quán', 'Chủ quán', 'Đơn 7 ngày'], down.rows.map((r) => el('tr', {},
        el('td', { 'data-label': 'Quán', class: 'ov-td-name' },
          el('b', { text: r.name || r.code || 'Quán' }),
          r.locked ? el('span', { class: 'ov-tag bad', text: 'Đang khoá' }) : null),
        careOwner(r),
        el('td', { 'data-label': 'Đơn 7 ngày' },
          el('div', { class: 'num', text: `${fmtN(r.orders_prev7)} → ${fmtN(r.orders_7d)}` }),
          el('div', { class: 'small ov-delta down num', text: `▼ ${fmtN(r.drop_pct)}%` })),
        careActions(r))))
      : emptyBox('Không có quán giảm mạnh', 'Chưa quán nào có đơn giảm từ một nửa trở lên.'));
    const idle = c.new_idle || { total: 0, rows: [] };
    $('ov-care-new-count').textContent = idle.total ? fmtN(idle.total) : '';
    clear($('ov-care-new')).append((idle.rows || []).length
      ? careTable(['Quán', 'Chủ quán', 'Tình trạng'], idle.rows.map((r) => el('tr', {},
        el('td', { 'data-label': 'Quán', class: 'ov-td-name' }, el('b', { text: r.name || r.code || 'Quán' })),
        careOwner(r),
        el('td', { 'data-label': 'Tình trạng' },
          el('div', { text: r.has_menu ? 'Có món, chưa bán' : 'Chưa có món' }),
          el('div', { class: 'small muted', text: `Tạo ${ago(r.created_at)}` })),
        careActions(r))))
      : emptyBox('Không có quán mới chờ', 'Quán tạo trong 14 ngày đều đã bán, hoặc chưa có quán mới.'));
  }

  // Drill-down lỗi app theo loại lỗi (mở Drawer liệt kê các quán & mẫu lỗi)
  async function openErrorDrilldown(tag, triggerEl) {
    const sk = el('div', { class: 'prof-rows' });
    showSkeletons(sk, 4, 'h-row');
    openDrawerPanel(`Lỗi: ${tag}`, [sk], triggerEl);
    try {
      const d = await rpc('admin_error_drilldown_v1', { p_tag: tag, p_include_test: state.includeTest, p_days: 7 });
      const stores = d.stores || [];
      const recent = d.recent || [];
      clear($('drawer-body')).append(
        el('div', { class: 'kv-grid' },
          QN.kv('Loại lỗi', d.tag || tag),
          QN.kv('Tổng số lỗi (7N)', fmtN(d.total_errors)),
          QN.kv('Quán bị ảnh hưởng', fmtN(stores.length)),
          QN.kv('Cập nhật gần nhất', recent[0] ? ago(recent[0].created_at) : '—'),
        ),
        QN.section(`Theo quán bị ảnh hưởng (${stores.length})`, true,
          stores.length ? el('div', { class: 'prof-rows' }, stores.map((st) => el('div', { class: 'prof-row' },
            el('div', {},
              el('b', { text: `${st.store_name || 'Quán'}${st.store_code ? ` (${st.store_code})` : ''}` }),
              el('div', { class: 'small muted', text: `${fmtN(st.error_count)} lỗi · ${fmtN(st.devices)} máy · ${ago(st.last_at)}` }),
              st.sample ? el('div', { class: 'small muted prof-pre', text: st.sample }) : null),
            el('button', {
              type: 'button', class: 'btn small', text: 'Hồ sơ quán',
              onclick: (ev) => window.QNStores.openStoreDetail({ id: st.store_id, name: st.store_name }, ev.currentTarget),
            }),
          ))) : el('p', { class: 'muted small', text: 'Không có quán nào.' })),
        QN.section(`Mẫu lỗi gần nhất (${recent.length})`, false,
          recent.length ? el('div', { class: 'prof-rows' }, recent.map((e) => el('div', { class: 'prof-err' },
            el('div', { class: 'tl-meta' },
              el('span', { text: fmtD(e.created_at) }),
              el('span', { class: 'badge code', text: e.store_name || e.store_code || '—' }),
              e.staff_name ? el('span', { text: e.staff_name }) : null),
            el('div', { class: 'prof-pre small', text: e.message || '' }),
          ))) : el('p', { class: 'muted small', text: 'Không có dòng log.' })),
      );
    } catch (err) {
      if (isAuthErr(err)) return;
      clear($('drawer-body')).append(errorBox('Không tải được chi tiết lỗi (cần áp migration nâng cấp v1).', () => openErrorDrilldown(tag, triggerEl)));
    }
  }

  function healthTable(heads, rows) {
    return el('table', { class: 'ov-coh' },
      el('thead', {}, el('tr', {}, ...heads.map((h, i) => el('th', { scope: 'col', class: i ? 'num-col' : '', text: h })))),
      el('tbody', {}, ...rows.map((cells) => el('tr', {},
        el('th', { scope: 'row', class: 'ov-coh-month' }, ...cells[0]),
        ...cells.slice(1).map((c, i) => el('td', { 'data-label': heads[i + 1], class: 'num-col num', text: c })),
      ))));
  }

  async function loadHealth(includeTest) {
    const gen = ++ovHealthGen;
    if (!$('ov-h-versions').children.length) showSkeletons($('ov-h-versions'), 2, 'h-row');
    let h;
    try {
      h = await rpc('admin_app_health_v1', { p_include_test: includeTest });
      if (gen !== ovHealthGen) return;
    } catch (err) {
      if (isAuthErr(err) || gen !== ovHealthGen) return;
      for (const id of ['ov-h-cover', 'ov-h-meta', 'ov-h-chart', 'ov-h-versions', 'ov-h-err-sum', 'ov-h-errors', 'ov-h-sources']) clear($(id));
      $('ov-h-versions').append(errorBox('Không tải được phiên bản và lỗi app.', () => loadHealth(includeTest)));
      return;
    }
    ovLastHealth = h;
    const cv = h.coverage || {};
    $('ov-h-cover').textContent = !Number(cv.selling_7d)
      ? 'Chưa quán nào có đơn trong 7 ngày qua.'
      : Number(cv.silent_7d)
        ? `${fmtN(cv.silent_7d)}/${fmtN(cv.selling_7d)} quán có đơn 7 ngày chưa báo nhịp (thường do còn bản app cũ).`
        : `Cả ${fmtN(cv.selling_7d)} quán có đơn 7 ngày đều đã báo nhịp.`;

    if (ovSub === 'health') drawHealthChart(h);

    const vs = h.versions || [];
    const maxDev = Math.max(1, ...vs.map((v) => Number(v.devices || 0)));
    clear($('ov-h-versions')).append(vs.length
      ? healthTable(['Nền tảng & phiên bản', 'Máy', 'Quán'], vs.map((v) => [
        [
          el('div', { class: 'ver-cell-top' },
            el('span', { text: `${PLATFORM_LABELS[v.platform] || v.platform} ${v.app_version} (${fmtN(v.build)})` }),
            el('span', { class: `badge ${v.is_latest ? 'good' : 'warn'}`, text: v.is_latest ? 'Mới nhất' : 'Bản cũ' })),
          CH.hBar(Number(v.devices || 0) / maxDev),
        ],
        fmtN(v.devices), fmtN(v.stores),
      ]))
      : emptyBox('Chưa có máy nào báo nhịp', 'Số liệu xuất hiện khi máy cập nhật lên bản app có nhịp.'));

    const er = h.errors || {};
    $('ov-h-err-sum').textContent = `7 ngày qua: ${fmtN(er.n_7d)} lỗi ở ${fmtN(er.stores_7d)} quán (kỳ trước ${fmtN(er.n_prev7)}). Lỗi văng: ${fmtN(er.uncaught_7d)}. Bấm vào dòng để soi quán bị lỗi.`;
    const top = er.top || [];
    clear($('ov-h-errors')).append(top.length
      ? el('table', { class: 'ov-coh' },
        el('thead', {}, el('tr', {},
          el('th', { scope: 'col', text: 'Loại lỗi' }),
          el('th', { scope: 'col', class: 'num-col', text: 'Lỗi' }),
          el('th', { scope: 'col', class: 'num-col', text: 'Quán' }),
          el('th', { scope: 'col', class: 'num-col', text: 'Gần nhất' }))),
        el('tbody', {}, ...top.map((e) => el('tr', { class: 'clickable-row', onclick: (ev) => openErrorDrilldown(e.tag, ev.currentTarget) },
          el('th', { scope: 'row', class: 'ov-coh-month' },
            el('button', { type: 'button', class: 'ov-link', text: `${e.tag} ›`, onclick: (ev) => { ev.stopPropagation(); openErrorDrilldown(e.tag, ev.currentTarget); } }),
            e.sample ? el('div', { class: 'small muted ov-h-sample', text: e.sample }) : null),
          el('td', { 'data-label': 'Lỗi', class: 'num-col num', text: fmtN(e.n) }),
          el('td', { 'data-label': 'Quán', class: 'num-col num', text: fmtN(e.stores) }),
          el('td', { 'data-label': 'Gần nhất', class: 'num-col num', text: ago(e.last_at) }),
        ))))
      : emptyBox('Không có lỗi', 'Không có lỗi nào được ghi trong 7 ngày qua.'));

    const src = h.sources || [];
    const totalSrc = Math.max(1, src.reduce((acc, s) => acc + Number(s.n || 0), 0));
    clear($('ov-h-sources')).append(src.length
      ? el('div', { class: 'src-list' }, ...src.map((s) => el('button', {
        type: 'button', class: 'src-row',
        onclick: () => window.QNStores.jumpFiltered({ sourceFilter: s.source }),
      },
        el('div', { class: 'src-row-top' },
          el('span', { class: 'src-name', text: SOURCE_LABELS[s.source] || s.source }),
          el('span', { class: 'num small muted', text: `${fmtN(s.n)} quán (${fmtPct(s.n, totalSrc)})` })),
        CH.hBar(Number(s.n || 0) / totalSrc),
      )))
      : emptyBox('Chưa có quán mới', 'Không có quán nào tạo trong 90 ngày qua.'));
  }

  function todoItem(value, label, cls, onClick) {
    return el('button', { type: 'button', class: `ov-todo-item ${cls}`, onclick: onClick },
      el('span', { class: 'ov-todo-v', text: fmtN(value) }),
      el('span', { class: 'ov-todo-k', text: label }),
    );
  }

  async function loadOverviewExtra(includeTest) {
    const gen = ++ovExtraGen;
    if (!$('ov-todo').children.length) {
      showSkeletons($('ov-todo'), 1, 'h-row');
      for (const id of ['ov-k-rev', 'ov-k-ord']) showSkeletons($(id), 1, 'h-kpi');
      for (const id of ['ov-top', 'ov-drop']) showSkeletons($(id), 3, 'h-row');
      showSkeletons($('ov-rev-chart'), 1, 'h-chart');
    }
    let x;
    try {
      x = await rpc('admin_overview_extra_v1', { p_include_test: includeTest });
      if (gen !== ovExtraGen) return;
    } catch (err) {
      if (isAuthErr(err) || gen !== ovExtraGen) return;
      for (const id of ['ov-todo', 'ov-top', 'ov-drop', 'ov-rev-chart', 'ov-rev-meta', 'ov-rev-sum']) clear($(id));
      fillKpi('ov-k-rev', 'Doanh số qua POS 7 ngày', '—', el('span', { class: 'muted', text: 'Không tải được' }));
      fillKpi('ov-k-ord', 'Đơn hoàn thành 7 ngày', '—', el('span', { class: 'muted', text: 'Không tải được' }));
      $('ov-rev-chart').append(emptyBox('Không tải được doanh số', 'Bấm "Thử lại" ở dải việc cần làm.'));
      $('ov-drop-count').textContent = '';
      ovRevPts = [];
      $('ov-todo').append(errorBox('Không tải được doanh số / việc hôm nay.', () => loadOverviewExtra(includeTest)));
      $('ov-suggest-card').hidden = true;
      return;
    }

    const t = x.todo || {};
    const drop = x.dropping || { total: 0, rows: [] };
    const planUrgent = Number(t.trial_ending || 0) + Number(t.trial_expired || 0) + Number(t.pro_ending || 0) + Number(t.pro_expired || 0) + Number(t.follow_ups_due || 0) + Number(t.billing_pending || 0);
    setNavBadge('nav-badge-plans', planUrgent);
    setNavBadge('nav-badge-support', Number(t.support_open || 0) + Number(t.support_in_progress || 0));

    const items = [
      [t.trial_ending, 'Sắp hết dùng thử', 'warn', () => window.QNPlans.goPlans('trial_ending')],
      [t.trial_expired, 'Đã hết dùng thử', 'bad', () => window.QNPlans.goPlans('trial_expired')],
      [Number(t.pro_ending || 0) + Number(t.pro_expired || 0), 'Gói Pro sắp / hết hạn', 'warn', () => window.QNPlans.goPlans('pro_due')],
      [t.follow_ups_due, 'Ghi chú cần gọi lại', 'warn', () => window.QNPlans.goPlans('follow_up')],
      [Number(t.support_open || 0) || Number(t.support_in_progress || 0),
        Number(t.support_open || 0) ? `Hỗ trợ mới${Number(t.support_in_progress || 0) ? ` (+${fmtN(t.support_in_progress)} xử lý)` : ''}` : 'Hỗ trợ đang xử lý',
        Number(t.support_open || 0) ? 'bad' : 'warn', () => window.QNSupport.jumpStatus(Number(t.support_open || 0) > 0 ? 'open' : 'in_progress')],
      [t.billing_pending, 'Đơn thu phí chờ duyệt', 'warn', () => window.QNPlans.goPlans('all', true)],
      [drop.total, 'Quán đang bỏ dùng', 'warn', () => $('ov-drop-panel').scrollIntoView({ behavior: 'smooth', block: 'start' })],
      [(x.test_suggest || []).length, 'Quán nghi là quán thử', 'warn', () => {
        $('ov-suggest-card').open = true;
        $('ov-suggest-card').scrollIntoView({ behavior: 'smooth', block: 'start' });
      }],
    ].filter((it) => Number(it[0] || 0) > 0);
    clear($('ov-todo')).append(...(items.length
      ? items.map((it) => todoItem(...it))
      : [el('p', { class: 'ov-todo-none muted', text: 'Hôm nay không có việc nào cần xử lý.' })]));

    const sa = x.sales || {};
    const byDay = sa.by_day || [];
    fillKpi('ov-k-rev', 'Doanh số qua POS 7 ngày', fmtMoneyShort(sa.revenue_7d),
      kpiDelta(sa.revenue_7d, sa.revenue_prev7, 'so với kỳ trước'),
      CH.sparkline(byDay.map((p) => p.revenue), 'Xu hướng doanh số 30 ngày'));
    fillKpi('ov-k-ord', 'Đơn hoàn thành 7 ngày', fmtN(sa.orders_7d),
      kpiDelta(sa.orders_7d, sa.orders_prev7, 'so với kỳ trước'),
      CH.sparkline(byDay.map((p) => p.n), 'Xu hướng số đơn 30 ngày'));

    clear($('ov-rev-sum')).append(
      `30 ngày: ${fmtMoneyShort(sa.revenue_30d)} · ${fmtN(sa.orders_30d)} đơn · ${fmtN(sa.stores_selling_7d)} quán có bán 7N · `,
      kpiDelta(sa.revenue_30d, sa.revenue_prev30, 'so với 30N trước'),
    );
    ovRevPts = byDay.map((p) => ({ day: p.day, revenue: Number(p.revenue || 0), orders: Number(p.n || 0) }));
    if (ovSub === 'ops') drawRevChart();

    const top = sa.top || [];
    const topMax = Math.max(1, ...top.map((r) => Number(r.revenue || 0)));
    clear($('ov-top')).append(...(top.length ? top.map((r, i) => el('li', { class: 'ov-top-row' },
      el('span', { class: 'ov-rank', text: String(i + 1) }),
      el('div', { class: 'ov-top-main' },
        el('div', { class: 'ov-top-line' },
          el('button', { type: 'button', class: 'ov-link', text: r.name || r.code || 'Quán', onclick: (ev) => window.QNStores.openStoreDetail(r, ev.currentTarget) }),
          el('span', { class: 'ov-top-val', text: fmtMoneyShort(r.revenue) })),
        CH.hBar(Number(r.revenue || 0) / topMax),
        el('span', { class: 'small muted', text: `${fmtN(r.orders)} đơn (30N) · ${fmtN(r.orders_7d)} đơn (7N)` })),
    )) : [el('li', {}, emptyBox('Chưa có quán bán', 'Chưa quán nào có đơn trong 30 ngày qua.'))]));

    $('ov-drop-count').textContent = drop.total ? fmtN(drop.total) : '';
    const dropBox = clear($('ov-drop'));
    if (!drop.rows || !drop.rows.length) {
      dropBox.append(emptyBox('Không có quán nào đang bỏ dùng', 'Mọi quán có bán trong 30 ngày đều còn bán tuần này.'));
    } else {
      const DROP_FIRST = 6;
      const td = (label, cls, ...kids) => el('td', { 'data-label': label, class: cls }, ...kids);
      const tbody = el('tbody', {}, ...drop.rows.map((r, i) => el('tr', { hidden: i >= DROP_FIRST },
        td('Quán', 'ov-td-name',
          el('b', { text: r.name || r.code || 'Quán' }),
          r.locked ? el('span', { class: 'ov-tag bad', text: 'Đang khoá' }) : null),
        td('Chủ quán', '',
          el('div', { text: r.owner_name || '—' }),
          r.owner_phone ? el('div', { class: 'small muted num', text: r.owner_phone }) : null),
        td('Đơn cuối', '',
          el('div', { text: ago(r.last_order_at) }),
          el('div', { class: 'small muted num', text: fmtDay(r.last_order_at) })),
        td('30 ngày', 'num-col',
          el('div', { class: 'num', text: fmtMoneyShort(r.revenue_30d) }),
          el('div', { class: 'small muted num', text: `${fmtN(r.orders_30d)} đơn` })),
        td('', 'ov-td-act',
          r.owner_phone ? el('a', { class: 'btn small', href: `tel:${String(r.owner_phone).replace(/[^+\d]/g, '')}`, text: 'Gọi' }) : null,
          el('button', { type: 'button', class: 'btn small', text: 'Hồ sơ', onclick: (ev) => window.QNStores.openStoreDetail(r, ev.currentTarget) })),
      )));
      dropBox.append(el('table', { class: 'ov-table' },
        el('thead', {}, el('tr', {},
          el('th', { scope: 'col', text: 'Quán' }),
          el('th', { scope: 'col', text: 'Chủ quán' }),
          el('th', { scope: 'col', text: 'Đơn cuối' }),
          el('th', { scope: 'col', class: 'num-col', text: '30 ngày' }),
          el('th', { scope: 'col' }, el('span', { class: 'ov-sr', text: 'Thao tác' })))),
        tbody));
      const foot = el('div', { class: 'ov-table-foot small muted' });
      if (drop.rows.length > DROP_FIRST) {
        const more = el('button', { type: 'button', class: 'btn small', text: `Xem thêm ${fmtN(drop.rows.length - DROP_FIRST)} quán`, onclick: () => {
          for (const n of tbody.querySelectorAll('tr[hidden]')) n.hidden = false;
          more.remove();
        } });
        foot.append(more);
      }
      if (Number(drop.total) > drop.rows.length) {
        foot.append(el('span', { text: `Hiện ${fmtN(drop.rows.length)} / ${fmtN(drop.total)} quán bán nhiều nhất.` }));
      }
      if (foot.childNodes.length) dropBox.append(foot);
    }

    ovSuggest = x.test_suggest || [];
    $('ov-suggest-card').hidden = !ovSuggest.length;
    $('ov-suggest-count').textContent = ovSuggest.length >= 100 ? '100+' : fmtN(ovSuggest.length);
    clear($('ov-suggest')).append(...ovSuggest.map((r) => {
      const cb = el('input', { type: 'checkbox', 'data-id': r.id });
      cb.checked = Number(r.orders_total || 0) === 0;
      return el('div', { class: 'ov-list-row' },
        el('label', { class: 'ov-check' }, cb,
          el('div', { class: 'ov-row-main' },
            el('b', { text: r.name || '(chưa đặt tên)' }),
            el('span', { class: 'small muted', text: `${r.reason === 'name_test' ? 'Tên có test / demo / thử' : 'Tên vô nghĩa, chưa bán đơn nào'} · tạo ${fmtDay(r.created_at)} · ${fmtN(r.orders_total)} đơn` }))),
        el('button', { type: 'button', class: 'btn small', text: 'Hồ sơ', onclick: (ev) => window.QNStores.openStoreDetail(r, ev.currentTarget) }),
      );
    }));
  }

  state.loaders.overview = async (params) => {
    if (params && params.sub) setOverviewSub(params.sub, true);
    const errBox = $('ov-error');
    errBox.hidden = true;
    clear(errBox);
    for (const id of ['ov-k-act', 'ov-k-new']) if (!$(id).children.length) showSkeletons($(id), 1, 'h-kpi');
    try {
      const includeTest = state.includeTest;
      loadOverviewExtra(includeTest);
      loadGrowth(includeTest);
      loadHealth(includeTest);
      loadCare(includeTest);
      const d = await rpc('admin_store_overview_v1', { p_include_test: includeTest });
      ovLastOverview = d;
      const now = new Date();
      $('ov-updated').textContent = `Cập nhật lúc ${pad2(now.getHours())}:${pad2(now.getMinutes())} · `
        + (includeTest ? `Đang tính cả ${fmtN(d.test_stores)} quán thử` : `Đã loại ${fmtN(d.test_stores)} quán thử khỏi số liệu`);
      const weeks = d.active_by_week || [];
      fillKpi('ov-k-act', 'Quán đang dùng tích cực', fmtN(d.active_7d),
        el('span', {},
          el('span', { class: 'muted', text: `${fmtPct(d.active_7d, d.total)} trên ${fmtN(d.total)} quán · 7 ngày` }),
          el('span', { class: 'muted ov-usage', id: 'ov-usage' })),
        CH.sparkline(weeks.slice(0, -1).map((w) => w.n), 'Xu hướng quán có đơn theo tuần'));
      fillKpi('ov-k-new', 'Quán mới 7 ngày', fmtN(d.new_7d),
        el('span', { class: 'muted', text: `+${fmtN(d.new_today)} hôm nay · ${fmtN(d.new_30d)} trong 30 ngày` }),
        CH.sparkline((d.new_by_day || []).slice(-30).map((p) => p.n), 'Xu hướng quán mới theo ngày'));
      paintUsage();
      renderFunnel(d);
      if (ovSub === 'growth') drawGrowthCharts(d);
    } catch (err) {
      if (isAuthErr(err)) return;
      clear($('ov-k-act')); clear($('ov-k-new'));
      errBox.hidden = false;
      errBox.append(errorBox('Không tải được tổng quan các quán.', () => state.loaders.overview()));
    }
  };

  state.logoutHooks.push(() => {
    ovRevPts = []; ovSuggest = []; ovGrowth = null; ovLastOverview = null; ovLastHealth = null;
    ovSub = 'ops';
    setOverviewSub('ops', true);
  });

  // Sự kiện nội bộ tab Tổng quan
  for (const b of document.querySelectorAll('#ov-subtabs .subtab')) {
    b.addEventListener('click', () => setOverviewSub(b.dataset.sub));
  }
  for (const [id, mode] of [['ov-rev-mode-rev', 'rev'], ['ov-rev-mode-ord', 'ord']]) {
    $(id).addEventListener('click', () => {
      ovRevMode = mode;
      for (const b of [$('ov-rev-mode-rev'), $('ov-rev-mode-ord')]) {
        const on = b.id === id; b.classList.toggle('on', on); b.setAttribute('aria-pressed', String(on));
      }
      if (ovRevPts.length) drawRevChart();
    });
  }
  for (const [id, days] of [['ov-rev-days-7', 7], ['ov-rev-days-30', 30]]) {
    $(id).addEventListener('click', () => {
      ovRevDays = days;
      for (const b of [$('ov-rev-days-7'), $('ov-rev-days-30')]) {
        const on = b.id === id; b.classList.toggle('on', on); b.setAttribute('aria-pressed', String(on));
      }
      if (ovRevPts.length) drawRevChart();
    });
  }
  $('ov-rev-cap-toggle').addEventListener('click', () => {
    ovRevCap = !ovRevCap;
    const btn = $('ov-rev-cap-toggle');
    btn.textContent = `Cắt đột biến: ${ovRevCap ? 'Bật' : 'Tắt'}`;
    btn.setAttribute('aria-pressed', String(ovRevCap));
    if (ovRevPts.length) drawRevChart();
  });
  $('ov-goto-versions').addEventListener('click', () => QN.showTab('system', { params: { sub: 'versions' } }));
  $('ov-refresh').addEventListener('click', () => state.loaders.overview());

  $('ov-suggest-mark').addEventListener('click', () => {
    const picked = [...$('ov-suggest').querySelectorAll('input[type=checkbox]:checked')].map((c) => c.getAttribute('data-id'));
    if (!picked.length) { toast('Chưa chọn quán nào'); return; }
    const names = ovSuggest.filter((r) => picked.includes(r.id)).map((r) => r.name || '(chưa đặt tên)');
    askConfirm(
      `Đánh dấu ${fmtN(picked.length)} quán là quán thử?`,
      `${names.slice(0, 8).join(', ')}${names.length > 8 ? ` và ${fmtN(names.length - 8)} quán khác` : ''}. Các quán này bị loại khỏi số liệu mặc định; vẫn bán hàng bình thường.`,
      'Đánh dấu quán thử',
      async () => {
        const btn = $('ov-suggest-mark');
        btn.disabled = true;
        try {
          await rpc('admin_stores_bulk_test_v1', { p_stores: picked, p_is_test: true });
          toast(`Đã đánh dấu ${fmtN(picked.length)} quán thử`);
        } catch (err) {
          if (isAuthErr(err)) return;
          // Fallback từng quán nếu máy chủ chưa áp bulk RPC
          let ok = 0;
          for (const id of picked) {
            try { await rpc('admin_set_test_store_v1', { p_store: id, p_is_test: true }); ok += 1; } catch { /* tiếp */ }
          }
          toast(`Đã đánh dấu ${fmtN(ok)} / ${fmtN(picked.length)} quán thử`);
        } finally { btn.disabled = false; }
        state.loaders.overview();
      },
    );
  });

  window.QNOverview = { setOverviewSub, openErrorDrilldown };
}());
