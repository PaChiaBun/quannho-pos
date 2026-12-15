// Tab 2: Quản lý Quán (bảng gọn trực quan, đếm chip, lọc đa chiều, bulk action, CSV) + Chủ quán & Chuỗi + Hồ sơ quán v2.
'use strict';

(function () {
  const QN = window.QNAdmin;
  const CH = window.QNCharts;
  const { $, el, clear, fmtN, fmtMoney, fmtMoneyShort, fmtShortDay, fmtDay, fmtD, ago, daysUntil,
          isoDay, vnToday, plusDays, endOfVnDay, nn, downloadCsv,
          MODULE_NAMES, SOURCE_LABELS, PLATFORM_LABELS, ACTION_NAMES, ADMIN_ERR, adminErrText, isAuthErr,
          rpc, toast, emptyBox, errorBox, showSkeletons, telLink, kv, section, snapshotText, planBadges, deltaBadge,
          openDrawerPanel, closeDrawer, askConfirm, openForm, setLastReload, state } = QN;

  const st = {
    sub: 'stores',
    filter: 'all',
    planFilter: 'all',
    sourceFilter: 'all',
    search: '',
    offset: 0,
    limit: 30,
    sort: 'default',
    owner: null,
    rows: [],
    total: 0,
    counts: null,
    selected: new Set(),
  };

  const ow = { search: '', onlyMulti: false, offset: 0, limit: 30, rows: [], total: 0 };

  let stGen = 0;
  let owGen = 0;
  let stTimer = null;
  let owTimer = null;
  let drawerChartMode = 'rev';

  // ── Điều phối sub-tab Quán / Chủ quán ───────────────────────────────────────
  function setStoresSub(sub, skipReload) {
    if (!['stores', 'owners'].includes(sub)) sub = 'stores';
    st.sub = sub;
    for (const b of document.querySelectorAll('#st-subtabs .subtab')) {
      const on = b.dataset.sub === sub;
      b.classList.toggle('on', on);
      b.setAttribute('aria-selected', String(on));
    }
    $('st-pane-stores').hidden = sub !== 'stores';
    $('st-pane-owners').hidden = sub !== 'owners';
    $('st-export-csv').hidden = sub !== 'stores';
    syncStoresHash();
    if (!skipReload) {
      if (sub === 'owners') loadOwners();
      else loadStores();
    }
  }

  function syncStoresHash() {
    if (state.activeTab !== 'stores') return;
    if (st.sub === 'owners') {
      QN.syncUrlHash('stores', { sub: 'owners', multi: ow.onlyMulti ? '1' : '', oq: ow.search });
    } else {
      QN.syncUrlHash('stores', {
        f: st.filter, pf: st.planFilter, sf: st.sourceFilter, sort: st.sort, q: st.search,
      });
    }
  }

  // ── Tiện ích trạng thái & hiển thị gọn ──────────────────────────────────────
  function storeActivityPill(s) {
    if (Number(s.orders_7d) > 0) return el('span', { class: 'badge good', text: 'Tích cực' });
    if (s.last_order_at) return el('span', { class: 'badge warn', text: 'Ngủ' });
    return el('span', { class: 'badge', text: 'Chưa bán' });
  }

  function storePlanCell(s) {
    const top = [];
    if (s.status === 'locked') {
      top.push(el('span', { class: 'badge bad', text: 'Khoá' }));
    } else if (s.plan === 'pro') {
      top.push(el('span', { class: 'badge info', text: 'Pro' }));
    } else {
      top.push(el('span', { class: 'badge', text: 'Dùng thử' }));
    }
    if (s.is_test) top.push(el('span', { class: 'badge bad', text: 'Thử' }));

    const ends = s.plan === 'pro' ? s.plan_ends_at : s.trial_ends_at;
    const left = daysUntil(ends);
    let subText = s.plan === 'pro' && !ends ? 'Không thời hạn' : ends ? `Đến ${fmtShortDay(ends)}` : 'Chưa đặt hạn';
    let subCls = 'small muted num';
    if (s.status !== 'locked' && left !== null) {
      if (left <= 0) { subText = `Hết ${fmtN(Math.max(1, -left))} ngày`; subCls = 'small ov-delta down num'; }
      else if (left <= 7) { subText = `Còn ${fmtN(left)} ngày`; subCls = 'small warn-text num'; }
    }
    return el('div', { class: 'st-plan-cell' },
      el('div', { class: 'turn-badges' }, ...top),
      el('div', { class: subCls, text: subText }),
    );
  }

  function updateBulkBar() {
    const bar = $('st-bulk-bar');
    const n = st.selected.size;
    bar.hidden = n === 0;
    if (n > 0) $('st-bulk-count').textContent = `Đã chọn ${fmtN(n)} quán`;
    const allCb = $('st-select-all');
    if (allCb) {
      const visibleIds = st.rows.map((r) => r.id);
      const checkedCount = visibleIds.filter((id) => st.selected.has(id)).length;
      allCb.checked = visibleIds.length > 0 && checkedCount === visibleIds.length;
      allCb.indeterminate = checkedCount > 0 && checkedCount < visibleIds.length;
    }
  }

  function paintChipState() {
    for (const c of document.querySelectorAll('#st-filters .chip')) {
      const f = c.dataset.f;
      const on = f === st.filter;
      c.classList.toggle('on', on);
      c.setAttribute('aria-pressed', String(on));
      const cntEl = c.querySelector('.chip-cnt');
      if (cntEl && st.counts && st.counts[f] !== undefined) {
        cntEl.textContent = fmtN(st.counts[f]);
      }
    }
  }

  function renderStoreOwnerFilter() {
    const box = clear($('st-owner-filter'));
    box.hidden = !st.owner;
    if (st.owner) {
      box.append(
        el('span', { text: `Đang lọc các quán của chủ: ${st.owner.name || 'Chủ quán'}` }),
        el('button', { type: 'button', class: 'btn small', text: 'Xem tất cả quán', onclick: () => setStoreOwner(null) }),
      );
    }
  }

  async function setStoreOwner(owner) {
    st.owner = owner;
    st.offset = 0;
    st.selected.clear();
    if (owner) {
      clearTimeout(stTimer);
      if (st.filter !== 'test') st.filter = 'all';
      st.planFilter = 'all'; $('st-plan-filter').value = 'all';
      st.sourceFilter = 'all'; $('st-source-filter').value = 'all';
      st.search = ''; $('st-search').value = '';
    }
    if (st.sub !== 'stores') setStoresSub('stores', true);
    await loadStores();
  }

  function sortableTh(label, field, numeric = false) {
    const [curField, curDir] = (st.sort || '').split(':');
    const isAct = curField === field;
    const arrow = isAct ? (curDir === 'asc' ? ' ↑' : ' ↓') : ' ↕';
    return el('th', { scope: 'col', class: numeric ? 'num-col' : '', 'aria-sort': isAct ? (curDir === 'asc' ? 'ascending' : 'descending') : 'none' },
      el('button', {
        type: 'button', class: `th-sort${isAct ? ' active' : ''}`, text: `${label}${arrow}`,
        onclick: () => {
          const next = st.sort === `${field}:desc` ? `${field}:asc` : `${field}:desc`;
          st.sort = next;
          if ([...$('st-sort').options].some((o) => o.value === next)) $('st-sort').value = next;
          st.offset = 0;
          loadStores();
        },
      }),
    );
  }

  function renderStoresList() {
    const list = clear($('st-list'));
    const rows = st.rows;
    updateBulkBar();
    if (!rows.length) {
      list.append(emptyBox('Không tìm thấy quán nào', 'Thử đổi bộ lọc trạng thái, gói hoặc từ khoá tìm kiếm.'));
      return;
    }

    // 1. Bảng gọn desktop (>= 1024px) — ~66px/dòng, không rớt dấu chấm lơ lửng
    const selectAllCb = el('input', {
      type: 'checkbox', id: 'st-select-all', 'aria-label': 'Chọn tất cả quán trên trang',
      onchange: (e) => {
        for (const r of rows) {
          if (e.target.checked) st.selected.add(r.id);
          else st.selected.delete(r.id);
        }
        for (const cb of list.querySelectorAll('.st-row-cb')) cb.checked = e.target.checked;
        updateBulkBar();
      },
    });

    const tbody = el('tbody', {});
    for (const s of rows) {
      const rowCb = el('input', {
        type: 'checkbox', class: 'st-row-cb', 'aria-label': `Chọn ${s.name || 'quán'}`,
        onchange: (e) => {
          if (e.target.checked) st.selected.add(s.id);
          else st.selected.delete(s.id);
          updateBulkBar();
        },
      });
      rowCb.checked = st.selected.has(s.id);

      const nStores = Number(s.owner_store_count || 0);
      const totalStaff = Number(s.staff_owner || 0) + Number(s.staff_manager || 0) + Number(s.staff_other || 0);
      const staffTip = `Chủ: ${s.staff_owner || 0} · Quản lý: ${s.staff_manager || 0} · Nhân viên: ${s.staff_other || 0}`;
      const verText = s.app_version
        ? `${PLATFORM_LABELS[s.app_platform] || s.app_platform || ''} ${s.app_version}`.trim()
        : 'Chưa báo nhịp';
      const followDue = s.next_follow_up && s.next_follow_up <= vnToday();

      tbody.append(el('tr', { 'data-store-id': s.id },
        el('td', { class: 'cb-col' }, rowCb),
        el('td', { class: 'st-col-name' },
          el('div', { class: 'st-name-line' },
            el('button', {
              type: 'button', class: 'st-name-btn', text: s.name || '(chưa đặt tên)',
              onclick: (ev) => openStoreDetail(s, ev.currentTarget),
            }),
            s.store_code ? el('span', { class: 'badge code st-code-mini', text: s.store_code }) : null,
          ),
          el('div', { class: 'st-meta-line' },
            el('span', { class: 'st-owner-txt', text: s.owner_name || 'Chưa rõ chủ' }),
            s.owner_user_id && nStores >= 2 ? el('button', {
              type: 'button', class: 'st-owner-pill', text: `${fmtN(nStores)} quán`,
              title: `Xem tất cả ${fmtN(nStores)} quán của chủ này`,
              onclick: () => setStoreOwner({ id: s.owner_user_id, name: s.owner_name }),
            }) : null,
            s.owner_phone ? telLink(s.owner_phone) : null,
          ),
        ),
        el('td', {}, storePlanCell(s)),
        el('td', { class: 'num-col' },
          el('div', { class: 'st-act-top' },
            storeActivityPill(s),
            el('strong', { class: 'num', text: `${fmtN(s.orders_7d)} đơn` }),
            deltaBadge(s.orders_7d, s.orders_prev7),
          ),
          el('div', { class: 'small muted num', text: `30N: ${fmtN(s.orders_30d)} · cuối ${ago(s.last_order_at)}` }),
        ),
        el('td', { class: 'num-col' },
          el('strong', { class: 'num', text: Number(s.revenue_30d) ? fmtMoneyShort(s.revenue_30d) : '0 đ' }),
          el('div', { class: 'small muted num', text: `7N: ${Number(s.revenue_7d) ? fmtMoneyShort(s.revenue_7d) : '0 đ'}` }),
        ),
        el('td', {},
          el('div', { class: 'st-health-top' },
            el('span', { class: `small ${s.app_version ? '' : 'muted'}`, text: verText }),
            Number(s.errors_7d) > 0 ? el('span', { class: 'badge bad', text: `${fmtN(s.errors_7d)} lỗi` }) : null,
            followDue ? el('span', { class: 'badge warn', text: 'Hẹn gọi' }) : null,
          ),
          el('div', { class: 'small muted num', title: staffTip, text: `${fmtN(s.menu_items)} món · ${fmtN(totalStaff)} NV · ${fmtN(s.devices)} máy` }),
        ),
        el('td', {},
          el('div', { class: 'st-row-actions' },
            el('button', { type: 'button', class: 'btn small primary-ghost', text: 'Hồ sơ', onclick: (ev) => openStoreDetail(s, ev.currentTarget) }),
            s.owner_phone ? el('a', { class: 'btn small', href: `tel:${String(s.owner_phone).replace(/[^+\d]/g, '')}`, text: 'Gọi' }) : null,
            el('button', { type: 'button', class: 'btn small', text: 'Ghi chú', onclick: () => actAddNote(s) }),
            el('button', { type: 'button', class: 'btn small', text: 'Boom', title: 'Xem hội thoại Boom của quán', onclick: () => jumpToStoreBoom(s) }),
          ),
        ),
      ));
    }

    const tableWrap = el('div', { class: 'st-table-wrap' },
      el('table', { class: 'st-table' },
        el('thead', {},
          el('tr', {},
            el('th', { scope: 'col', class: 'cb-col' }, selectAllCb),
            sortableTh('Quán & Chủ quán', 'name', false),
            el('th', { scope: 'col', text: 'Gói & Hạn' }),
            sortableTh('Hoạt động 7N', 'orders_7d', true),
            sortableTh('Doanh số 30N', 'revenue_30d', true),
            sortableTh('Sức khỏe & Menu', 'errors_7d', false),
            el('th', { scope: 'col', class: 'num-col', text: 'Thao tác' }),
          ),
        ),
        tbody,
      ),
    );

    // 2. Thẻ gọn cho điện thoại & máy tính bảng (< 1024px)
    const cardsWrap = el('div', { class: 'st-cards' });
    for (const s of rows) {
      const nStores = Number(s.owner_store_count || 0);
      const totalStaff = Number(s.staff_owner || 0) + Number(s.staff_manager || 0) + Number(s.staff_other || 0);
      const verText = s.app_version ? `${PLATFORM_LABELS[s.app_platform] || s.app_platform} ${s.app_version}` : 'Chưa báo nhịp';
      cardsWrap.append(el('article', { class: 'st-card', 'data-store-id': s.id },
        el('div', { class: 'st-card-head' },
          el('div', { class: 'st-card-title' },
            el('div', { class: 'st-name-line' },
              el('button', { type: 'button', class: 'st-name-btn', text: s.name || '(chưa đặt tên)', onclick: (ev) => openStoreDetail(s, ev.currentTarget) }),
              s.store_code ? el('span', { class: 'badge code st-code-mini', text: s.store_code }) : null),
            el('div', { class: 'st-meta-line' },
              el('span', { text: s.owner_name || 'Chưa rõ chủ' }),
              s.owner_user_id && nStores >= 2 ? el('button', {
                type: 'button', class: 'st-owner-pill', text: `${fmtN(nStores)} quán`,
                onclick: () => setStoreOwner({ id: s.owner_user_id, name: s.owner_name }),
              }) : null,
              s.owner_phone ? telLink(s.owner_phone) : null)),
          el('div', { class: 'st-card-badges' },
            storeActivityPill(s),
            s.status === 'locked' ? el('span', { class: 'badge bad', text: 'Khoá' })
              : s.plan === 'pro' ? el('span', { class: 'badge info', text: 'Pro' }) : null,
            Number(s.errors_7d) > 0 ? el('span', { class: 'badge bad', text: `${fmtN(s.errors_7d)} lỗi` }) : null)),
        el('div', { class: 'st-card-metrics' },
          el('div', { class: 'st-metric' }, el('span', { text: 'Đơn 7N / 30N' }),
            el('b', {}, `${fmtN(s.orders_7d)} / ${fmtN(s.orders_30d)} `, deltaBadge(s.orders_7d, s.orders_prev7))),
          el('div', { class: 'st-metric' }, el('span', { text: 'Doanh số 30N' }),
            el('b', { text: Number(s.revenue_30d) ? fmtMoneyShort(s.revenue_30d) : '0 đ' })),
          el('div', { class: 'st-metric' }, el('span', { text: 'Đơn gần nhất' }), el('b', { text: ago(s.last_order_at) })),
          el('div', { class: 'st-metric' }, el('span', { text: 'Menu · NV · App' }),
            el('b', { text: `${fmtN(s.menu_items)} món · ${fmtN(totalStaff)} NV` }),
            el('div', { class: 'small muted', text: verText }))),
        el('div', { class: 'st-card-actions' },
          el('button', { type: 'button', class: 'btn small primary', text: 'Hồ sơ quán', onclick: (ev) => openStoreDetail(s, ev.currentTarget) }),
          s.owner_phone ? el('a', { class: 'btn small', href: `tel:${String(s.owner_phone).replace(/[^+\d]/g, '')}`, text: 'Gọi' }) : null,
          el('button', { type: 'button', class: 'btn small', text: 'Ghi chú', onclick: () => actAddNote(s) }),
          el('button', { type: 'button', class: 'btn small', text: 'Boom', onclick: () => jumpToStoreBoom(s) })),
      ));
    }

    list.append(tableWrap, cardsWrap);
    updateBulkBar();
  }

  async function loadStores() {
    const gen = ++stGen;
    paintChipState();
    renderStoreOwnerFilter();
    syncStoresHash();
    if (!st.rows.length) showSkeletons($('st-list'), 5, 'h-row');
    try {
      const [sortField, sortDir] = st.sort && st.sort !== 'default' ? st.sort.split(':') : ['default', 'desc'];
      let d;
      try {
        d = await rpc('admin_store_list_v3', {
          p_filter: st.filter,
          p_plan_filter: st.planFilter,
          p_source_filter: st.sourceFilter,
          p_search: st.search || null,
          p_include_test: state.includeTest,
          p_limit: st.limit,
          p_offset: st.offset,
          p_sort: sortField,
          p_dir: sortDir,
          p_owner: st.owner ? st.owner.id : null,
        });
      } catch (e3) {
        if (isAuthErr(e3)) throw e3;
        // Fallback an toàn về v2 nếu migration v3 chưa áp lên DB
        const safeSort = ['default', 'orders_7d', 'orders_30d', 'last_order_at', 'created_at', 'menu_items', 'name'].includes(sortField) ? sortField : 'default';
        d = await rpc('admin_store_list_v2', {
          p_filter: st.filter, p_search: st.search || null, p_include_test: state.includeTest,
          p_limit: st.limit, p_offset: st.offset, p_sort: safeSort, p_dir: sortDir,
          p_owner: st.owner ? st.owner.id : null,
        });
      }
      if (gen !== stGen) return;
      st.rows = d.rows || [];
      st.total = Number(d.total || 0);
      st.counts = d.counts || null;
      paintChipState();
      $('st-total').textContent = `${fmtN(st.total)} quán`;
      renderStoresList();
      $('st-page').textContent = st.total ? `${fmtN(st.offset + 1)}–${fmtN(Math.min(st.offset + st.limit, st.total))} / ${fmtN(st.total)}` : '0 / 0';
      $('st-prev').disabled = st.offset === 0;
      $('st-next').disabled = st.offset + st.limit >= st.total;
    } catch (err) {
      if (gen !== stGen || isAuthErr(err)) return;
      clear($('st-list')).append(errorBox('Không tải được danh sách quán.', () => loadStores()));
    }
  }

  // ── Phân khu 2B: Chủ quán & Chuỗi ───────────────────────────────────────────
  async function loadOwners() {
    const gen = ++owGen;
    syncStoresHash();
    showSkeletons($('ow-list'), 4, 'h-row');
    try {
      const d = await rpc('admin_owners_list_v1', {
        p_search: ow.search || null,
        p_include_test: state.includeTest,
        p_only_multi: ow.onlyMulti,
        p_limit: ow.limit,
        p_offset: ow.offset,
      });
      if (gen !== owGen) return;
      ow.rows = d.rows || [];
      ow.total = Number(d.total || 0);
      const pill = $('ow-multi-pill');
      if (Number(d.multi_total) > 0) { pill.textContent = `${fmtN(d.multi_total)} đa quán`; pill.hidden = false; }
      else pill.hidden = true;
      $('st-total').textContent = `${fmtN(ow.total)} chủ quán`;

      const box = clear($('ow-list'));
      if (!ow.rows.length) {
        box.append(emptyBox('Không tìm thấy chủ quán nào', 'Thử bỏ lọc "Chỉ chủ từ 2 quán" hoặc đổi từ khoá.'));
      } else {
        for (const o of ow.rows) {
          box.append(el('article', { class: 'turn-card pl-card' },
            el('div', { class: 'turn-top' },
              el('div', { class: 'pl-head' },
                el('strong', { class: 'ow-name', text: o.name || '(chưa đặt tên)' }),
                el('div', { class: 'st-meta-line' },
                  o.phone ? telLink(o.phone) : el('span', { class: 'muted small', text: 'Không có SĐT' }),
                  el('span', { class: 'small muted', text: `Tạo ${fmtDay(o.created_at)}` }))),
              el('div', { class: 'turn-badges' },
                el('span', { class: 'badge info', text: `${fmtN(o.store_count)} quán` }),
                Number(o.active_stores) > 0 ? el('span', { class: 'badge good', text: `${fmtN(o.active_stores)} tích cực` }) : null,
                Number(o.pro_stores) > 0 ? el('span', { class: 'badge', text: `${fmtN(o.pro_stores)} Pro` }) : null,
                Number(o.locked_stores) > 0 ? el('span', { class: 'badge bad', text: `${fmtN(o.locked_stores)} khoá` }) : null)),
            el('div', { class: 'small muted num', text: `Tổng doanh số 30N: ${fmtMoneyShort(o.revenue_30d)} · ${fmtN(o.orders_30d)} đơn (${fmtN(o.orders_7d)} đơn 7N) · Đơn cuối: ${ago(o.last_order_at)}` }),
            el('div', { class: 'turn-badges' }, ...(o.stores || []).map((ms) => el('button', {
              type: 'button', class: `chip chip-sm${ms.status === 'locked' ? ' chip-bad' : ''}`,
              text: `${ms.name || ms.code || 'Quán'} (${fmtN(ms.orders_7d)} đơn)`,
              onclick: (ev) => openStoreDetail({ id: ms.id, name: ms.name }, ev.currentTarget),
            }))),
            el('div', { class: 'st-row-actions pl-actions' },
              el('button', { type: 'button', class: 'btn small primary-ghost', text: 'Lọc các quán của chủ này', onclick: () => setStoreOwner({ id: o.owner_id, name: o.name }) }),
              el('button', { type: 'button', class: 'btn small', text: 'Hỗ trợ tài khoản', onclick: (ev) => window.QNSupport.openAccount(o.owner_id, ev.currentTarget, null) }),
            ),
          ));
        }
      }
      $('ow-page').textContent = ow.total ? `${fmtN(ow.offset + 1)}–${fmtN(Math.min(ow.offset + ow.limit, ow.total))} / ${fmtN(ow.total)}` : '0 / 0';
      $('ow-prev').disabled = ow.offset === 0;
      $('ow-next').disabled = ow.offset + ow.limit >= ow.total;
    } catch (err) {
      if (gen !== owGen || isAuthErr(err)) return;
      clear($('ow-list')).append(errorBox('Không tải được danh sách chủ quán (cần áp migration nâng cấp v1).', () => loadOwners()));
    }
  }

  // ── Thao tác quản trị quán (đơn lẻ & hàng loạt) ─────────────────────────────
  function afterAdminChange() {
    const jobs = [];
    if (state.profileStoreId && !$('drawer').hidden) jobs.push(loadStoreProfile(state.profileStoreId, null, true));
    if (state.activeTab === 'plans' && state.loaders.plans) jobs.push(state.loaders.plans());
    else if (state.activeTab === 'stores') jobs.push(st.sub === 'owners' ? loadOwners() : loadStores());
    setLastReload(Promise.all(jobs));
    QN.refreshSidebarBadges();
  }

  function actExtendTrial(s) {
    openForm({
      title: `Gia hạn dùng thử — ${s.name || 'quán'}`,
      desc: `Hiện tại: ${s.trial_ends_at ? `dùng thử đến ${fmtDay(s.trial_ends_at)}` : 'chưa có hạn'}. Số ngày cộng thêm tính từ hạn cũ (nếu đã hết hạn thì tính từ hôm nay).`,
      fields: [
        { name: 'days', label: 'Cộng thêm (ngày)', type: 'number', value: 14, min: 1, max: 365 },
        { name: 'note', label: 'Ghi chú (tuỳ chọn)', type: 'textarea', maxlength: 500 },
      ],
      okLabel: 'Gia hạn',
      onSubmit: async (v) => {
        const days = Number(v.days);
        if (!Number.isInteger(days) || days < 1 || days > 365) return ADMIN_ERR.BAD_DAYS;
        try { await rpc('admin_store_extend_trial_v1', { p_store: s.id, p_days: days, p_note: nn(v.note) }); }
        catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
        toast(`Đã gia hạn thêm ${days} ngày`);
        afterAdminChange();
        return null;
      },
    });
  }

  function actSetPlan(s) {
    const toPro = s.plan !== 'pro';
    openForm({
      title: `Đổi gói — ${s.name || 'quán'}`,
      desc: `Hiện tại: ${snapshotText(s)}.`,
      fields: [
        {
          name: 'plan', label: 'Gói mới', type: 'select', value: toPro ? 'pro' : 'free',
          options: [['pro', 'Pro (trả phí)'], ['free', 'Free (về dùng thử)']],
          onChange: (val) => {
            for (const n of ['ends', 'amount']) {
              const box = $('form-body').querySelector(`[data-field="${n}"]`);
              if (box) box.hidden = val !== 'pro';
            }
          },
        },
        { name: 'ends', label: 'Pro đến hết ngày (để trống = không thời hạn)', type: 'date',
          value: s.plan === 'pro' && s.plan_ends_at ? isoDay(new Date(s.plan_ends_at)) : plusDays(30), min: plusDays(1) },
        { name: 'amount', label: 'Số tiền đã thu (tuỳ chọn)', type: 'text', hint: 'Ví dụ 1.500.000 — chỉ cần gõ số' },
        { name: 'note', label: 'Ghi chú (tuỳ chọn)', type: 'textarea', maxlength: 500 },
      ],
      okLabel: 'Lưu gói',
      onSubmit: async (v) => {
        const pro = v.plan === 'pro';
        let ends = null;
        if (pro && v.ends) { ends = endOfVnDay(v.ends); if (!ends) return ADMIN_ERR.BAD_ENDS_AT; }
        let amount = null;
        if (pro && v.amount !== '') {
          amount = QN.parseVnd(v.amount);
          if (!Number.isInteger(amount)) return ADMIN_ERR.BAD_AMOUNT;
        }
        try { await rpc('admin_store_set_plan_v1', { p_store: s.id, p_plan: v.plan, p_ends_at: ends, p_amount_vnd: amount, p_note: nn(v.note) }); }
        catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
        toast(pro ? 'Đã chuyển sang gói Pro' : 'Đã chuyển về gói Free');
        afterAdminChange();
        return null;
      },
    });
    if (!toPro) {
      for (const n of ['ends', 'amount']) {
        const box = $('form-body').querySelector(`[data-field="${n}"]`);
        if (box) box.hidden = true;
      }
    }
  }

  function actToggleLock(s) {
    const locking = s.status !== 'locked';
    openForm({
      title: locking ? `Khoá quán — ${s.name || 'quán'}` : `Mở khoá quán — ${s.name || 'quán'}`,
      desc: locking
        ? 'Mọi máy của quán ngừng bán hàng, xem báo cáo và đọc / ghi dữ liệu ngay; app hiện màn "Quán đang tạm khoá". Mở khoá lại bất cứ lúc nào.'
        : 'Quán dùng lại bình thường ngay (máy đang mở app bấm "Kiểm tra lại").',
      fields: [{ name: 'reason', label: locking ? 'Lý do khoá (bắt buộc, chỉ quản trị thấy)' : 'Ghi chú (tuỳ chọn)', type: 'textarea', maxlength: 500 }],
      okLabel: locking ? 'Khoá quán' : 'Mở khoá',
      danger: locking,
      onSubmit: async (v) => {
        if (locking && v.reason.length < 3) return ADMIN_ERR.REASON_REQUIRED;
        try { await rpc('admin_store_set_locked_v1', { p_store: s.id, p_locked: locking, p_reason: nn(v.reason) }); }
        catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
        toast(locking ? 'Đã khoá quán' : 'Đã mở khoá quán');
        afterAdminChange();
        return null;
      },
    });
  }

  function actAddNote(s) {
    openForm({
      title: `Ghi chú chăm sóc — ${s.name || 'quán'}`,
      fields: [
        { name: 'body', label: 'Nội dung (đã gọi, khách cần gì…)', type: 'textarea', maxlength: 2000 },
        { name: 'follow', label: 'Hẹn gọi lại ngày (tuỳ chọn)', type: 'date', min: vnToday() },
      ],
      okLabel: 'Lưu ghi chú',
      onSubmit: async (v) => {
        if (!v.body) return ADMIN_ERR.BAD_BODY;
        try { await rpc('admin_store_note_add_v1', { p_store: s.id, p_body: v.body, p_follow_up_on: v.follow || null }); }
        catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
        toast('Đã lưu ghi chú');
        afterAdminChange();
        return null;
      },
    });
  }

  async function toggleNoteDone(note, done) {
    try {
      await rpc('admin_store_note_done_v1', { p_id: note.id, p_done: done });
      toast(done ? 'Đã đánh dấu xong' : 'Đã mở lại hẹn gọi');
      afterAdminChange();
    } catch (err) { if (!isAuthErr(err)) toast('Không lưu được thay đổi'); }
  }

  function promptToggleTestStore(s, triggerEl) {
    const nextTest = !s.is_test;
    const storeName = s.name || '(chưa đặt tên)';
    askConfirm(
      nextTest ? 'Đánh dấu quán thử?' : 'Bỏ đánh dấu quán thử?',
      nextTest
        ? `Quán "${storeName}" sẽ được xếp vào nhóm quán thử và loại khỏi các thống kê mặc định.`
        : `Quán "${storeName}" sẽ trở lại danh sách quán thật trong báo cáo tổng quan.`,
      nextTest ? 'Đánh dấu quán thử' : 'Bỏ đánh dấu',
      async () => {
        try {
          await rpc('admin_set_test_store_v1', { p_store: s.id, p_is_test: nextTest });
          toast(nextTest ? 'Đã đánh dấu quán thử' : 'Đã bỏ đánh dấu quán thử');
          if (!$('drawer').hidden) closeDrawer();
          afterAdminChange();
        } catch { toast('Không lưu được thay đổi'); }
        finally { if (triggerEl && document.body.contains(triggerEl)) triggerEl.focus(); }
      },
    );
  }

  function jumpToStoreBoom(s) {
    if (!$('drawer').hidden) closeDrawer();
    window.QNBoom.jumpToStore({ id: s.id, name: s.name || s.store_code || 'Quán' });
  }

  // ── Hồ sơ quán chi tiết v2 (8 thẻ KPI chẵn 4x2 + chuyển quán Trước/Sau + toggle Doanh số/Đơn) ──
  function openStoreDetail(s, triggerEl) {
    loadStoreProfile(s.id, triggerEl, false, s);
  }

  async function loadStoreProfile(storeId, triggerEl, keep, row) {
    state.activeTurnShortcut = null;
    state.accountOpenId = null;
    state.profileStoreId = storeId;
    const idx = st.rows.findIndex((r) => r.id === storeId);
    const navNodes = idx >= 0 ? [
      el('button', { type: 'button', class: 'btn small', text: '↑ Trước', disabled: idx <= 0, onclick: () => loadStoreProfile(st.rows[idx - 1].id, null, false, st.rows[idx - 1]) }),
      el('button', { type: 'button', class: 'btn small', text: '↓ Sau', disabled: idx >= st.rows.length - 1, onclick: () => loadStoreProfile(st.rows[idx + 1].id, null, false, st.rows[idx + 1]) }),
    ] : [];

    if (!keep) {
      const sk = el('div', { class: 'kv-grid' });
      showSkeletons(sk, 8, 'h-row');
      openDrawerPanel((row && row.name) || 'Hồ sơ quán', [sk], triggerEl, { navNodes });
    }
    let d;
    try {
      try { d = await rpc('admin_store_detail_v2', { p_store: storeId }); }
      catch (e2) {
        if (isAuthErr(e2)) throw e2;
        d = await rpc('admin_store_detail_v1', { p_store: storeId });
      }
    } catch (err) {
      if (isAuthErr(err) || state.profileStoreId !== storeId || $('drawer').hidden) return;
      clear($('drawer-body')).append(errorBox('Không tải được hồ sơ quán.', () => loadStoreProfile(storeId, null, true)));
      return;
    }
    if (state.profileStoreId !== storeId || $('drawer').hidden) return;
    renderStoreProfile(d);
  }

  function renderStoreProfile(d) {
    const s = d.store;
    const sales = d.sales || {};
    const boom = d.boom || {};
    const sess = d.sessions || {};
    const hbs = d.heartbeats || [];
    const qrs = d.qr_channels || [];
    const bills = d.billing_orders || [];
    const mem = d.boom_memory;
    $('drawer-title').textContent = s.name || '(chưa đặt tên)';
    const avg = Number(sales.orders_30d) ? Number(sales.revenue_30d) / Number(sales.orders_30d) : 0;

    const actions = el('div', { class: 'review-actions prof-actions' },
      s.plan !== 'pro' ? el('button', { type: 'button', class: 'btn primary', text: 'Gia hạn dùng thử', onclick: () => actExtendTrial(s) }) : null,
      el('button', { type: 'button', class: 'btn', text: 'Đổi gói', onclick: () => actSetPlan(s) }),
      el('button', { type: 'button', class: 'btn', text: 'Ghi chú', onclick: () => actAddNote(s) }),
      el('button', { type: 'button', class: 'btn', text: 'Hội thoại Boom', onclick: () => jumpToStoreBoom(s) }),
      el('button', { type: 'button', class: 'btn', text: s.is_test ? 'Bỏ quán thử' : 'Quán thử', onclick: (ev) => promptToggleTestStore(s, ev.currentTarget) }),
      el('button', { type: 'button', class: `btn ${s.status === 'locked' ? '' : 'danger'}`, text: s.status === 'locked' ? 'Mở khoá quán' : 'Khoá quán', onclick: () => actToggleLock(s) }),
    );

    const owner = d.owner;
    const ownerCard = el('div', { class: 'card prof-owner' },
      el('div', { class: 'prof-owner-row' },
        el('div', {},
          el('span', { class: 'muted small', text: 'Chủ quán' }),
          el('b', { class: 'prof-owner-name', text: (owner && owner.name) || '—' })),
        el('div', { class: 'prof-owner-phone' }, owner && owner.phone ? telLink(owner.phone) : el('span', { class: 'muted', text: 'Không có SĐT' }))),
      el('div', { class: 'small muted', text: `Tạo quán ${fmtDay(s.created_at)} · Mã ${s.store_code || '—'} · Nguồn: ${SOURCE_LABELS[s.signup_source || 'unknown'] || s.signup_source}` }),
    );

    // 8 ô KPI chẵn (4x2 desktop, 2x4 mobile — không còn ô mồ côi)
    const latestHb = hbs[0];
    const kpis = el('div', { class: 'kv-grid kv-grid-8' },
      kv('Doanh số 7 ngày', fmtMoneyShort(sales.revenue_7d),
        el('span', {}, `${fmtN(sales.orders_7d)} đơn `, deltaBadge(sales.orders_7d, sales.orders_prev7))),
      kv('Doanh số 30 ngày', fmtMoneyShort(sales.revenue_30d), `${fmtN(sales.orders_30d)} đơn · TB ${fmtMoneyShort(avg)}/đơn`),
      kv('Đơn gần nhất', ago(sales.last_order_at), sales.last_order_at ? fmtD(sales.last_order_at) : 'Chưa phát sinh'),
      kv('Thực đơn & Nhân sự', `${fmtN(d.menu_items)} món`, `${fmtN(d.pin_staff && d.pin_staff.active)}/${fmtN(d.pin_staff && d.pin_staff.total)} NV · ${fmtN((d.accounts || []).length)} TK`),
      kv('Nhịp app & Máy', `${fmtN(hbs.length || (d.devices || []).length)} máy`,
        latestHb ? `${PLATFORM_LABELS[latestHb.platform] || latestHb.platform} ${latestHb.app_version} (${latestHb.build})` : 'Chưa báo nhịp'),
      kv('Lỗi app (14 ngày)', fmtN(d.errors_14d), Number(d.errors_14d) > 0 ? 'Cần kiểm tra log bên dưới' : 'Ổn định', Number(d.errors_14d) > 0 ? 'kv-bad' : ''),
      kv('Boom AI (30 ngày)', `${fmtN(boom.turns_30d)} lượt`,
        `Tháng: $${Number(boom.cost_month_usd ?? boom.cost_usd_30d ?? 0).toFixed(4)} · Hôm nay: ${fmtN(boom.turns_today || 0)}`),
      kv('Phiên đăng nhập', `${fmtN(sess.active)} đang sống`, `${fmtN((sess.recent || []).length)} lần gần đây`),
    );

    // Biểu đồ 30 ngày có chuyển Doanh số / Số đơn
    const chartBox = el('div', { class: 'chart chart-box' });
    const chartMeta = el('div', { class: 'chart-readout' });
    const btnRev = el('button', { type: 'button', class: `ov-seg-btn${drawerChartMode === 'rev' ? ' on' : ''}`, text: 'Doanh số', 'aria-pressed': String(drawerChartMode === 'rev') });
    const btnOrd = el('button', { type: 'button', class: `ov-seg-btn${drawerChartMode === 'ord' ? ' on' : ''}`, text: 'Số đơn', 'aria-pressed': String(drawerChartMode === 'ord') });
    const drawStoreChart = () => {
      const byRev = drawerChartMode === 'rev';
      btnRev.classList.toggle('on', byRev); btnRev.setAttribute('aria-pressed', String(byRev));
      btnOrd.classList.toggle('on', !byRev); btnOrd.setAttribute('aria-pressed', String(!byRev));
      CH.renderChart(chartBox, chartMeta, (d.sales_by_day || []).map((p) => ({ ...p, n: Number(byRev ? p.revenue : p.orders || 0) })), {
        capOutlier: true,
        axisFmt: byRev ? fmtMoneyShort : fmtN,
        ariaLabel: `Biểu đồ ${byRev ? 'doanh số' : 'số đơn'} 30 ngày của quán`,
        xAxisLabel: (p, isLast) => (isLast ? 'Hôm nay' : fmtShortDay(p.day)),
        tooltipLabel: (p, isLast) => (isLast ? `Hôm nay ${fmtShortDay(p.day)}` : `Ngày ${fmtShortDay(p.day)}`),
        valueText: (p) => `${fmtMoney(p.revenue)} · ${fmtN(p.orders)} đơn`,
        summaryText: (sum) => (byRev ? `Tổng ${fmtMoneyShort(sum)} trong 30 ngày` : `${fmtN(sum)} đơn trong 30 ngày`),
        emptyNode: () => emptyBox('Chưa có đơn trong 30 ngày', 'Quán chưa phát sinh đơn hoàn thành nào.'),
      });
    };
    btnRev.addEventListener('click', () => { drawerChartMode = 'rev'; drawStoreChart(); });
    btnOrd.addEventListener('click', () => { drawerChartMode = 'ord'; drawStoreChart(); });
    const salesCard = el('div', { class: 'card' },
      el('div', { class: 'card-head' },
        el('div', {}, el('h3', { text: 'Đơn & doanh số 30 ngày' }), chartMeta),
        el('div', { class: 'ov-seg', role: 'group', 'aria-label': 'Chuyển số liệu quán' }, btnRev, btnOrd)),
      chartBox,
    );
    drawStoreChart();

    const notes = d.notes || [];
    const notesBody = notes.length
      ? el('div', { class: 'timeline' }, notes.map((n) => {
        const due = n.follow_up_on && !n.done_at;
        const overdue = due && n.follow_up_on <= vnToday();
        return el('div', { class: 'tl-item' },
          el('div', { class: 'tl-meta' },
            el('span', { text: fmtD(n.created_at) }),
            el('span', { text: n.author || '' }),
            n.follow_up_on ? el('span', { class: `badge ${n.done_at ? 'good' : overdue ? 'bad' : 'warn'}`,
              text: n.done_at ? `Đã gọi (hẹn ${fmtDay(n.follow_up_on)})` : `Hẹn gọi ${fmtDay(n.follow_up_on)}` }) : null),
          el('div', { class: 'tl-detail prof-pre', text: n.body }),
          n.follow_up_on ? el('div', { class: 'tl-actions' }, el('button', {
            type: 'button', class: 'btn small', text: n.done_at ? 'Mở lại hẹn' : 'Đánh dấu đã gọi',
            onclick: () => toggleNoteDone(n, !n.done_at),
          })) : null,
        );
      }))
      : el('p', { class: 'muted small', text: 'Chưa có ghi chú. Bấm "Ghi chú" để ghi lại cuộc gọi và hẹn gọi lại.' });

    const hbBody = el('div', { class: 'prof-rows' }, hbs.length ? hbs.map((v) => el('div', { class: 'prof-row' },
      el('div', {},
        el('b', { text: `${PLATFORM_LABELS[v.platform] || v.platform} · ${v.app_version} (build ${v.build})` }),
        el('div', { class: 'small muted code-text', text: String(v.device_id || '').slice(0, 14) })),
      el('span', { class: 'small muted', text: ago(v.last_seen) }),
    )) : el('p', { class: 'muted small', text: 'Chưa có thiết bị nào báo nhịp trong 30 ngày qua.' }));

    const qrBody = el('div', { class: 'prof-rows' }, qrs.length ? qrs.map((q) => el('div', { class: 'prof-row' },
      el('div', {},
        el('b', { text: q.type === 'TABLE_SHARED' ? 'QR Tại bàn chung' : q.type === 'COUNTER_TAKEAWAY' ? 'QR Mang đi / Quầy' : q.name || q.type }),
        q.locked_at ? el('div', { class: 'small ov-delta down', text: `Bị khoá chống spam lúc ${fmtD(q.locked_at)} (${q.locked_reason || 'flood'})` }) : null),
      el('span', { class: `badge ${q.locked_at ? 'bad' : q.is_active ? 'good' : ''}`, text: q.locked_at ? 'Khoá spam' : q.is_active ? 'Đang bật' : 'Đang tắt' }),
    )) : el('p', { class: 'muted small', text: 'Quán chưa kích hoạt kênh QR gọi món.' }));

    const memBody = mem ? el('div', { class: 'prof-rows' },
      mem.profile ? el('div', { class: 'prof-row' }, el('div', {},
        el('b', { text: mem.profile.loai_quan || 'Hồ sơ quán Boom' }),
        el('div', { class: 'small muted', text: [mem.profile.khach_chinh, mem.profile.gio_mo, mem.profile.muc_tieu].filter(Boolean).join(' · ') || 'Chưa điền chi tiết' }),
      ), el('span', { class: `badge ${mem.profile.tat ? 'warn' : 'good'}`, text: mem.profile.tat ? 'Đang tắt' : 'Đang bật' })) : null,
      ...(mem.notes || []).map((n) => el('div', { class: 'prof-row' },
        el('div', {}, el('div', { class: 'small', text: n.noi_dung }), el('div', { class: 'small muted', text: `${n.loai} · ${n.nguon}` })),
        el('span', { class: 'badge', text: n.trang_thai }))),
      !mem.profile && !(mem.notes || []).length ? el('p', { class: 'muted small', text: 'Boom chưa lưu ghi nhớ nào cho quán này.' }) : null,
    ) : el('p', { class: 'muted small', text: 'Bộ nhớ quán chưa có dữ liệu.' });

    const billsBody = el('div', { class: 'prof-rows' }, bills.length ? bills.map((b) => el('div', { class: 'prof-row' },
      el('div', {},
        el('b', { text: `${b.code} · ${b.plan_name || `${b.months} tháng`} · ${fmtMoney(b.amount_vnd)}` }),
        el('div', { class: 'small muted', text: b.paid_at ? `Đã trả ${fmtD(b.paid_at)}` : `Tạo ${fmtD(b.created_at)}` })),
      el('span', { class: `badge ${b.status === 'paid' ? 'good' : b.status === 'pending' ? 'warn' : ''}`, text: b.status }),
    )) : el('p', { class: 'muted small', text: 'Chưa có đơn thanh toán.' }));

    const mods = (d.modules || []).filter((m) => typeof m === 'string');
    const modBox = el('div', { class: 'turn-badges' },
      mods.length ? mods.map((m) => el('span', { class: 'badge', text: MODULE_NAMES[m] || m })) : el('span', { class: 'muted small', text: 'Chưa lưu cấu hình module' }));

    const acts = d.actions || [];
    const actsBody = acts.length
      ? el('div', { class: 'timeline' }, acts.map((a) => el('div', { class: 'tl-item' },
        el('div', { class: 'tl-meta' }, el('span', { text: fmtD(a.created_at) }), el('span', { text: a.author || '' }),
          a.amount_vnd != null ? el('span', { class: 'badge good', text: `Thu ${fmtMoney(a.amount_vnd)}` }) : null),
        el('div', { class: 'tl-title', text: ACTION_NAMES[a.action] || a.action }),
        el('div', { class: 'tl-detail', text: `${snapshotText(a.before)} → ${snapshotText(a.after)}` }),
        a.note ? el('div', { class: 'tl-detail prof-pre', text: `“${a.note}”` }) : null)))
      : el('p', { class: 'muted small', text: 'Chưa có thao tác quản trị nào trên quán này.' });

    const accounts = d.accounts || [];
    const accBody = el('div', { class: 'prof-rows' }, accounts.length ? accounts.map((a) => el('div', { class: 'prof-row' },
      el('div', {}, el('b', { text: a.name || '(chưa đặt tên)' }),
        el('div', { class: 'small muted', text: `${a.is_owner ? 'Chủ quán' : (a.role || '—')} · vào ${fmtDay(a.joined)}` })),
      el('div', { class: 'prof-row-end' },
        a.phone ? telLink(a.phone) : null,
        a.phone ? el('button', { type: 'button', class: 'btn small', text: 'Hỗ trợ', onclick: (ev) => window.QNSupport.openAccountByPhone(a.phone, ev.currentTarget) }) : null),
    )) : el('p', { class: 'muted small', text: 'Chưa có tài khoản.' }));

    const devices = d.devices || [];
    const devBody = el('div', { class: 'prof-rows' }, devices.length ? devices.map((v) => el('div', { class: 'prof-row' },
      el('div', {}, el('b', { text: v.staff || 'Máy chưa rõ người dùng' }),
        el('div', { class: 'small muted code-text', text: `${String(v.device || '').slice(0, 8)}… · ${fmtN(v.logs)} nhật ký` })),
      el('div', { class: 'prof-row-end' },
        el('span', { class: 'small', text: ago(v.last_seen) }),
        Number(v.errors) ? el('span', { class: 'badge bad', text: `${fmtN(v.errors)} lỗi` }) : null),
    )) : el('p', { class: 'muted small', text: 'Không có máy nào ghi nhật ký trong 30 ngày.' }));

    const recent = sess.recent || [];
    const sessBody = el('div', { class: 'prof-rows' }, recent.length ? recent.map((r) => el('div', { class: 'prof-row' },
      el('div', {}, el('b', { text: r.user || '—' }),
        el('div', { class: 'small muted', text: `Đăng nhập ${fmtD(r.at)} · dùng gần nhất ${fmtD(r.last_used)}` })),
      el('span', { class: `badge ${r.live ? 'good' : ''}`, text: r.live ? 'Đang dùng' : 'Đã hết' }),
    )) : el('p', { class: 'muted small', text: 'Chưa có lần đăng nhập nào.' }));

    const errs = d.errors || [];
    const errBody = el('div', { class: 'prof-rows' }, errs.length ? errs.map((e) => el('div', { class: 'prof-err' },
      el('div', { class: 'tl-meta' }, el('span', { text: fmtD(e.at) }), el('span', { class: 'badge code', text: e.tag || '—' }),
        el('span', { text: e.staff || '' })),
      el('div', { class: 'prof-pre small', text: e.message || '' }),
    )) : el('p', { class: 'muted small', text: 'Không có lỗi trong 14 ngày.' }));

    clear($('drawer-body')).append(
      el('div', { class: 'turn-badges' }, ...planBadges(s), s.is_test ? el('span', { class: 'badge bad', text: 'Quán thử' }) : null),
      actions,
      ownerCard,
      kpis,
      salesCard,
      section(`Ghi chú chăm sóc (${notes.length})`, true, notesBody),
      section(`Nhịp app & Phiên bản thiết bị (${hbs.length})`, hbs.length > 0, hbBody),
      section(`Kênh QR gọi món (${qrs.length})`, qrs.some((q) => !!q.locked_at), qrBody),
      section(`Bộ nhớ quán Boom${mem ? ` (${fmtN(mem.notes_active || 0)} ghi nhớ)` : ''}`, false, memBody),
      section(`Lịch sử thao tác quản trị (${acts.length})`, acts.length > 0, actsBody),
      section(`Lịch sử đơn thanh toán (${bills.length})`, false, billsBody),
      section(`Module đang bật (${mods.length})`, false, modBox),
      section(`Tài khoản đăng nhập (${accounts.length})`, false, accBody),
      section(`Thiết bị ghi nhật ký (${devices.length})`, false, devBody),
      section('Lần đăng nhập gần đây', false, sessBody),
      section(`Lỗi app 14 ngày (${fmtN(d.errors_14d)})`, Number(d.errors_14d) > 0, errBody),
    );
  }

  // ── Nối sự kiện tab Quán ────────────────────────────────────────────────────
  for (const b of document.querySelectorAll('#st-subtabs .subtab')) {
    b.addEventListener('click', () => setStoresSub(b.dataset.sub));
  }
  for (const c of document.querySelectorAll('#st-filters .chip')) {
    c.addEventListener('click', () => {
      st.filter = c.dataset.f;
      st.offset = 0;
      st.selected.clear();
      loadStores();
    });
  }
  $('st-search').addEventListener('input', () => {
    clearTimeout(stTimer);
    stTimer = setTimeout(() => { st.search = $('st-search').value.trim(); st.offset = 0; loadStores(); }, 320);
  });
  $('st-plan-filter').addEventListener('change', () => { st.planFilter = $('st-plan-filter').value; st.offset = 0; loadStores(); });
  $('st-source-filter').addEventListener('change', () => { st.sourceFilter = $('st-source-filter').value; st.offset = 0; loadStores(); });
  $('st-sort').addEventListener('change', () => { st.sort = $('st-sort').value; st.offset = 0; loadStores(); });
  $('st-refresh').addEventListener('click', () => (st.sub === 'owners' ? loadOwners() : loadStores()));
  $('st-prev').addEventListener('click', () => { st.offset = Math.max(0, st.offset - st.limit); loadStores(); });
  $('st-next').addEventListener('click', () => { st.offset += st.limit; loadStores(); });

  $('ow-search').addEventListener('input', () => {
    clearTimeout(owTimer);
    owTimer = setTimeout(() => { ow.search = $('ow-search').value.trim(); ow.offset = 0; loadOwners(); }, 320);
  });
  $('ow-only-multi').addEventListener('change', () => { ow.onlyMulti = $('ow-only-multi').checked; ow.offset = 0; loadOwners(); });
  $('ow-prev').addEventListener('click', () => { ow.offset = Math.max(0, ow.offset - ow.limit); loadOwners(); });
  $('ow-next').addEventListener('click', () => { ow.offset += ow.limit; loadOwners(); });

  // Xuất CSV danh sách quán đang xem
  $('st-export-csv').addEventListener('click', () => {
    if (!st.rows.length) { toast('Không có dữ liệu để xuất'); return; }
    downloadCsv(
      `quannho-stores-${vnToday()}.csv`,
      ['Tên quán', 'Mã quán', 'Chủ quán', 'SĐT chủ', 'Gói', 'Trạng thái', 'Hết hạn', 'Đơn 7N', 'Đơn 7N trước', 'Đơn 30N', 'Doanh số 7N', 'Doanh số 30N', 'Lỗi 7N', 'Nền tảng', 'Phiên bản', 'Món menu', 'Ngày tạo'],
      st.rows.map((s) => [
        s.name || '', s.store_code || '', s.owner_name || '', s.owner_phone || '',
        s.plan || '', s.status || '', fmtDay(s.plan === 'pro' ? s.plan_ends_at : s.trial_ends_at),
        s.orders_7d || 0, s.orders_prev7 || 0, s.orders_30d || 0, s.revenue_7d || 0, s.revenue_30d || 0,
        s.errors_7d || 0, s.app_platform || '', s.app_version || '', s.menu_items || 0, fmtDay(s.created_at),
      ]),
    );
    toast(`Đã xuất ${fmtN(st.rows.length)} quán ra CSV`);
  });

  // Thao tác hàng loạt
  $('st-bulk-clear').addEventListener('click', () => {
    st.selected.clear();
    for (const cb of document.querySelectorAll('.st-row-cb')) cb.checked = false;
    updateBulkBar();
  });

  async function runBulkTest(isTest) {
    const ids = [...st.selected];
    if (!ids.length) return;
    askConfirm(
      isTest ? `Đánh dấu ${fmtN(ids.length)} quán là quán thử?` : `Bỏ đánh dấu quán thử cho ${fmtN(ids.length)} quán?`,
      isTest ? 'Các quán đã chọn sẽ bị loại khỏi số liệu mặc định; vẫn bán hàng bình thường.' : 'Các quán đã chọn sẽ tính lại vào số liệu tổng quan.',
      isTest ? 'Đánh dấu quán thử' : 'Bỏ quán thử',
      async () => {
        try {
          const r = await rpc('admin_stores_bulk_test_v1', { p_stores: ids, p_is_test: isTest });
          toast(`Đã cập nhật ${fmtN(r.changed)} quán`);
          st.selected.clear();
          loadStores();
        } catch (err) { if (!isAuthErr(err)) toast(adminErrText(err)); }
      },
    );
  }
  $('st-bulk-mark-test').addEventListener('click', () => runBulkTest(true));
  $('st-bulk-unmark-test').addEventListener('click', () => runBulkTest(false));
  $('st-bulk-extend').addEventListener('click', () => {
    const ids = [...st.selected];
    if (!ids.length) return;
    openForm({
      title: `Gia hạn dùng thử hàng loạt (${fmtN(ids.length)} quán)`,
      desc: 'Chỉ áp dụng cho các quán đang dùng thử (gói Free); quán Pro sẽ tự động được bỏ qua.',
      fields: [
        { name: 'days', label: 'Cộng thêm (ngày)', type: 'number', value: 14, min: 1, max: 365 },
        { name: 'note', label: 'Lý do / ghi chú', type: 'textarea', maxlength: 500, placeholder: 'Ví dụ: Gia hạn chăm sóc tháng 12' },
      ],
      okLabel: 'Gia hạn hàng loạt',
      onSubmit: async (v) => {
        const days = Number(v.days);
        if (!Number.isInteger(days) || days < 1 || days > 365) return ADMIN_ERR.BAD_DAYS;
        try {
          const r = await rpc('admin_stores_bulk_extend_trial_v1', { p_stores: ids, p_days: days, p_note: nn(v.note) });
          toast(`Đã gia hạn ${fmtN(r.updated)} quán${Number(r.skipped_pro) ? ` (bỏ qua ${fmtN(r.skipped_pro)} quán Pro)` : ''}`);
          st.selected.clear();
          afterAdminChange();
          return null;
        } catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
      },
    });
  });

  state.loaders.stores = async (params) => {
    if (params) {
      if (params.f) st.filter = params.f;
      if (params.pf) { st.planFilter = params.pf; $('st-plan-filter').value = params.pf; }
      if (params.sf) { st.sourceFilter = params.sf; $('st-source-filter').value = params.sf; }
      if (params.sort) { st.sort = params.sort; if ([...$('st-sort').options].some((o) => o.value === params.sort)) $('st-sort').value = params.sort; }
      if (params.q !== undefined) { st.search = params.q; $('st-search').value = params.q; }
      if (params.sub === 'owners') {
        ow.onlyMulti = params.multi === '1'; $('ow-only-multi').checked = ow.onlyMulti;
        if (params.oq !== undefined) { ow.search = params.oq; $('ow-search').value = params.oq; }
        setStoresSub('owners', false);
        return;
      }
    }
    setStoresSub('stores', false);
  };

  state.logoutHooks.push(() => {
    st.rows = []; st.total = 0; st.offset = 0; st.counts = null; st.owner = null; st.selected.clear();
    st.filter = 'all'; st.planFilter = 'all'; st.sourceFilter = 'all'; st.search = ''; st.sort = 'default'; st.sub = 'stores';
    $('st-plan-filter').value = 'all'; $('st-source-filter').value = 'all'; $('st-sort').value = 'default';
    ow.rows = []; ow.total = 0; ow.offset = 0; ow.search = ''; ow.onlyMulti = false; $('ow-only-multi').checked = false;
  });

  function jumpFiltered({ filter, planFilter, sourceFilter }) {
    st.owner = null;
    st.offset = 0;
    st.selected.clear();
    st.filter = filter || 'all';
    st.planFilter = planFilter || 'all'; $('st-plan-filter').value = st.planFilter;
    st.sourceFilter = sourceFilter || 'all'; $('st-source-filter').value = st.sourceFilter;
    st.sub = 'stores';
    QN.showTab('stores');
  }

  window.QNStores = {
    openStoreDetail, actExtendTrial, actSetPlan, actToggleLock, actAddNote, afterAdminChange, jumpFiltered,
  };
}());
