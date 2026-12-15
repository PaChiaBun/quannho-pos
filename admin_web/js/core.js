// Lõi dùng chung cho trang quản trị Quán Nhỏ (/admin).
// Chốt an toàn: tuyệt đối không dùng innerHTML (chỉ textContent / createTextNode); vé chỉ lưu ở sessionStorage.
'use strict';

(function (global) {
  const isBrowser = typeof document !== 'undefined' && typeof window !== 'undefined';
  const CFG = (isBrowser && window.QN_ADMIN_CONFIG) || {};
  const API = CFG.supabaseUrl || '/supabase';
  const KEY = 'qn_admin_jwt';
  const THEME_KEY = 'qn_admin_theme';
  const TAB_KEY = 'qn_admin_tab';
  const INCL_TEST_KEY = 'qn_admin_incl_test';
  const SVG_NS = 'http://www.w3.org/2000/svg';
  const $ = (id) => (isBrowser ? document.getElementById(id) : null);

  // ── Tiện ích DOM an toàn ────────────────────────────────────────────────────
  function el(tag, attrs, ...kids) {
    const node = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v === undefined || v === null || v === false || k === 'style') continue;
      if (k === 'class') node.className = v;
      else if (k === 'text') node.textContent = String(v);
      else if (k.startsWith('on') && typeof v === 'function') node.addEventListener(k.slice(2), v);
      else node.setAttribute(k, v === true ? '' : String(v));
    }
    for (const c of kids.flat(Infinity)) {
      if (c === null || c === undefined || c === false) continue;
      node.append(c instanceof Node ? c : document.createTextNode(String(c)));
    }
    return node;
  }

  function svgEl(tag, attrs, ...kids) {
    const node = document.createElementNS(SVG_NS, tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v === undefined || v === null || v === false || k === 'style') continue;
      if (k === 'text') node.textContent = String(v);
      else if (k.startsWith('on') && typeof v === 'function') node.addEventListener(k.slice(2), v);
      else node.setAttribute(k, String(v));
    }
    for (const c of kids.flat(Infinity)) {
      if (c === null || c === undefined || c === false) continue;
      node.append(c instanceof Node ? c : document.createTextNode(String(c)));
    }
    return node;
  }

  function clear(node) {
    if (!node) return node;
    while (node.firstChild) node.removeChild(node.firstChild);
    return node;
  }

  // ── Định dạng số, tiền & ngày giờ Việt Nam ──────────────────────────────────
  const pad2 = (n) => String(n).padStart(2, '0');
  const fmtN = (n) => Number(n || 0).toLocaleString('vi-VN');
  const fmtMoney = (n) => `${fmtN(Math.round(Number(n || 0)))}đ`;

  function fmtMoneyShort(n) {
    const v = Number(n || 0);
    const f = (x) => x.toLocaleString('vi-VN', { maximumFractionDigits: x < 10 ? 1 : 0 });
    if (Math.abs(v) >= 1e9) return `${f(v / 1e9)} tỷ`;
    if (Math.abs(v) >= 1e6) return `${f(v / 1e6)}tr`;
    if (Math.abs(v) >= 1e3) return `${f(v / 1e3)}k`;
    return fmtN(v);
  }

  function fmtPct(num, den) {
    if (!den || den <= 0) return '0%';
    return `${((Number(num || 0) / Number(den)) * 100).toLocaleString('vi-VN', { maximumFractionDigits: 1 })}%`;
  }

  function fmtShortDay(s) {
    if (!s) return '—';
    const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(s));
    if (m && String(s).length <= 10) return `${m[3]}/${m[2]}`;
    const d = new Date(s);
    if (Number.isNaN(d.getTime())) return '—';
    return `${pad2(d.getDate())}/${pad2(d.getMonth() + 1)}`;
  }

  function fmtDay(s) {
    if (!s) return '—';
    const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(s));
    if (m && String(s).length <= 10) return `${m[3]}/${m[2]}/${m[1]}`;
    const d = new Date(s);
    if (Number.isNaN(d.getTime())) return '—';
    return `${pad2(d.getDate())}/${pad2(d.getMonth() + 1)}/${d.getFullYear()}`;
  }

  function fmtD(s) {
    if (!s) return '—';
    const d = new Date(s);
    if (Number.isNaN(d.getTime())) return '—';
    return `${pad2(d.getDate())}/${pad2(d.getMonth() + 1)} ${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
  }

  function ago(s) {
    if (!s) return 'Chưa có';
    const diffDays = (Date.now() - new Date(s).getTime()) / 86400000;
    if (diffDays < 0.04) return 'Vừa xong';
    if (diffDays < 1) return 'Hôm nay';
    if (diffDays < 2) return 'Hôm qua';
    return `${Math.floor(diffDays)} ngày trước`;
  }

  function daysUntil(ts) {
    if (!ts) return null;
    return Math.ceil((new Date(ts).getTime() - Date.now()) / 86400000);
  }

  const VN_DAY = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Ho_Chi_Minh', year: 'numeric', month: '2-digit', day: '2-digit' });
  const isoDay = (d) => VN_DAY.format(d);
  const vnToday = () => isoDay(new Date());
  const plusDays = (n) => isoDay(new Date(Date.now() + n * 86400000));
  const endOfVnDay = (v) => (/^\d{4}-\d{2}-\d{2}$/.test(v) ? `${v}T23:59:59+07:00` : null);
  const nn = (v) => (v ? v : null);

  function parseVnd(v) {
    const digits = String(v || '').replace(/[.,\s]|đ$|vnd$/gi, '');
    return /^\d{1,11}$/.test(digits) ? Number(digits) : NaN;
  }

  // Bảo vệ chống CSV formula injection + BOM UTF-8 cho Excel
  function csvCell(v) {
    let s = v === null || v === undefined ? '' : String(v);
    if (/^[=+\-@\t\r]/.test(s)) s = `'${s}`;
    if (/[",\r\n]/.test(s)) s = `"${s.replace(/"/g, '""')}"`;
    return s;
  }

  function buildCsv(headers, rows) {
    const lines = [headers.map(csvCell).join(',')];
    for (const row of rows) lines.push(row.map(csvCell).join(','));
    return `\uFEFF${lines.join('\r\n')}`;
  }

  function downloadCsv(filename, headers, rows) {
    const blob = new Blob([buildCsv(headers, rows)], { type: 'text/csv;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  }

  // Đọc & ghi URL hash (#stores?f=active&pf=pro)
  function parseHash(rawHash) {
    const h = String(rawHash || '').replace(/^#/, '');
    const qIdx = h.indexOf('?');
    const tab = (qIdx >= 0 ? h.slice(0, qIdx) : h) || '';
    const params = {};
    if (qIdx >= 0) {
      const sp = new URLSearchParams(h.slice(qIdx + 1));
      for (const [k, v] of sp.entries()) params[k] = v;
    }
    return { tab, params };
  }

  function buildHash(tab, params) {
    const sp = new URLSearchParams();
    for (const [k, v] of Object.entries(params || {})) {
      if (v !== undefined && v !== null && v !== '' && v !== 'all' && v !== 'default') {
        sp.set(k, String(v));
      }
    }
    const qs = sp.toString();
    return qs ? `#${tab}?${qs}` : `#${tab}`;
  }

  // ── Từ điển nhãn tiếng Việt dùng chung ──────────────────────────────────────
  const MODULE_NAMES = {
    pos: 'Bán hàng', table: 'Quản lý Bàn', kitchen: 'Bếp', bill_printer: 'In hoá đơn',
    qr_order: 'QR gọi món', kho: 'Kho hàng', kho_pro: 'Kho chuyên nghiệp',
    finance: 'Thu chi', report: 'Báo cáo', chain: 'Báo cáo chuỗi',
    loyalty: 'Khách hàng', staff: 'Nhân viên', chamcong: 'Chấm công',
    tinhluong: 'Lương', kay_ops: 'Vận hành', log_viewer: 'Nhật ký',
    tinh_gio: 'Tính giờ',
  };

  const SOURCE_LABELS = {
    friend: 'Bạn bè giới thiệu', facebook: 'Facebook', google: 'Google',
    sales: 'Nhân viên bán hàng', other: 'Khác', unknown: 'Chưa rõ',
  };

  const PLATFORM_LABELS = {
    web: 'Web', android: 'Android', ios: 'iPhone / iPad',
    windows: 'Windows', macos: 'Mac', linux: 'Linux',
  };

  const ACTION_NAMES = {
    extend_trial: 'Gia hạn dùng thử', set_plan: 'Đổi gói', lock: 'Khoá quán',
    unlock: 'Mở khoá quán', self_extend: 'Chủ quán tự gia hạn 30 ngày', payment: 'Thu tiền gói Pro',
    temp_password: 'Cấp mật khẩu tạm', clear_quick_pin: 'Xoá PIN nhanh',
    owner_set_password: 'Chủ quán đặt mật khẩu mới', owner_set_name: 'Chủ quán đổi tên',
    self_set_name: 'Tự đổi tên', bulk_test_store: 'Đánh dấu quán thử hàng loạt',
    bulk_extend_trial: 'Gia hạn dùng thử hàng loạt', app_version_upsert: 'Cập nhật phiên bản app',
    app_version_delete: 'Xoá bản ghi phiên bản app', announcement_upsert: 'Lưu thông báo nền tảng',
    announcement_toggle: 'Bật / tắt thông báo nền tảng', boom_cache_upsert: 'Cập nhật bộ nhớ Boom',
    boom_changelog_add: 'Thêm nhật ký dạy Boom', admin_password_change: 'Đổi mật khẩu quản trị',
  };

  const ADMIN_ERR = {
    BAD_DAYS: 'Số ngày phải từ 1 đến 365.',
    PLAN_NOT_TRIAL: 'Quán đang dùng gói Pro — đổi về Free trước khi gia hạn dùng thử.',
    BAD_ENDS_AT: 'Ngày hết hạn phải sau hôm nay (tối đa 10 năm).',
    BAD_AMOUNT: 'Số tiền không hợp lệ — chỉ gõ số, ví dụ 1500000.',
    BAD_PLAN: 'Gói không hợp lệ.',
    NOTE_TOO_LONG: 'Ghi chú quá dài.',
    REASON_REQUIRED: 'Cần ghi lý do (ít nhất 3 ký tự).',
    NO_CHANGE: 'Quán đã ở trạng thái này rồi.',
    NOT_FOUND: 'Không tìm thấy dữ liệu.',
    BAD_BODY: 'Nội dung không hợp lệ.',
    BAD_TITLE: 'Tiêu đề cần từ 2 đến 120 ký tự.',
    BAD_DATE: 'Ngày hẹn không hợp lệ.',
    TOO_LONG: 'Tối đa 300 ký tự.',
    EMPTY_SELECTION: 'Chưa chọn quán nào.',
    TOO_MANY_ITEMS: 'Chỉ thao tác tối đa 100 quán mỗi lần.',
    BAD_PLATFORM: 'Nền tảng không hợp lệ.',
    BAD_VERSION: 'Phiên bản phải theo dạng 1.0.9.',
    BAD_BUILD: 'Số build phải là số nguyên dương.',
    BAD_URL: 'Đường dẫn phải bắt đầu bằng https:// hoặc /.',
    BAD_QUESTIONS: 'Cần ít nhất 1 câu hỏi mẫu (tối đa 30).',
    BAD_ANSWER: 'Câu trả lời cần từ 1 đến 2000 ký tự.',
    CHUNKS_REQUIRED: 'Loại Hướng dẫn cần ít nhất 1 mã đoạn hướng dẫn.',
    CHUNK_NOT_FOUND: 'Không tìm thấy mã đoạn hướng dẫn trong bản hiện hành.',
    WRONG_PASSWORD: 'Mật khẩu hiện tại không đúng.',
    PASSWORD_TOO_SHORT: 'Mật khẩu mới phải từ 10 ký tự trở lên.',
    PASSWORD_UNCHANGED: 'Mật khẩu mới phải khác mật khẩu hiện tại.',
  };
  const adminErrText = (err) => ADMIN_ERR[err && err.message] || 'Không lưu được, vui lòng thử lại.';
  const isAuthErr = (err) => !!(err && ['NO_TOKEN', 'UNAUTHORIZED', 'FORBIDDEN'].includes(err.message));

  // ── Trạng thái chung toàn phiên ─────────────────────────────────────────────
  const state = {
    sessionGen: 0,
    includeTest: false,
    activeTab: 'overview',
    activeTurnShortcut: null,
    lastFocusEl: null,
    profileStoreId: null,
    accountOpenId: null,
    loaders: {},
    logoutHooks: [],
    routeParams: {},
  };

  function loadIncludeTest() {
    if (!isBrowser) return false;
    try {
      state.includeTest = sessionStorage.getItem(INCL_TEST_KEY) === '1';
    } catch { state.includeTest = false; }
    syncIncludeTestDom();
    return state.includeTest;
  }

  function syncIncludeTestDom() {
    if (!isBrowser) return;
    for (const cb of document.querySelectorAll('input[data-sync-test="1"]')) {
      cb.checked = state.includeTest;
    }
  }

  function setIncludeTest(val, triggerReload) {
    state.includeTest = !!val;
    if (isBrowser) {
      try { sessionStorage.setItem(INCL_TEST_KEY, state.includeTest ? '1' : '0'); } catch { /* bỏ qua */ }
      syncIncludeTestDom();
    }
    if (triggerReload && state.loaders[state.activeTab]) {
      state.loaders[state.activeTab]();
    }
  }

  // ── Toast & Trạng thái rỗng / lỗi / skeleton ───────────────────────────────
  function toast(msg) {
    const t = $('toast');
    if (!t) return;
    t.textContent = msg;
    t.hidden = false;
    clearTimeout(toast._t);
    toast._t = setTimeout(() => { t.hidden = true; }, 2800);
  }

  function emptyBox(title, subtitle) {
    const ico = svgEl('svg', { viewBox: '0 0 24 24', 'aria-hidden': 'true' },
      svgEl('rect', { x: 3, y: 4, width: 18, height: 16, rx: 3 }),
      svgEl('path', { d: 'M8 10h8M8 14h5' }),
    );
    return el('div', { class: 'empty-state' },
      el('div', { class: 'empty-ico' }, ico),
      el('strong', { text: title }),
      subtitle ? el('p', { class: 'muted small', text: subtitle }) : null,
    );
  }

  function errorBox(msg, onRetry) {
    return el('div', { class: 'error-state' },
      el('strong', { text: msg || 'Không tải được dữ liệu từ máy chủ.' }),
      el('button', { type: 'button', class: 'btn small', text: 'Thử lại', onclick: onRetry }),
    );
  }

  function showSkeletons(container, count, cls = 'h-row') {
    clear(container);
    for (let i = 0; i < count; i++) container.append(el('div', { class: `skel ${cls}` }));
  }

  function telLink(phone) {
    const digits = String(phone || '').replace(/[^\d+]/g, '');
    if (digits.length < 8) return el('span', { class: 'muted', text: phone || '—' });
    return el('a', { class: 'link', href: `tel:${digits}`, text: phone });
  }

  function kv(label, value, sub, extraCls) {
    return el('div', { class: `kv-box${extraCls ? ` ${extraCls}` : ''}` },
      el('span', { text: label }),
      el('b', { text: value }),
      sub ? (sub instanceof Node ? el('div', { class: 'kv-sub small' }, sub) : el('small', { class: 'muted', text: sub })) : null,
    );
  }

  function section(title, open, ...kids) {
    return el('details', { class: 'card prof-section', open: open || undefined },
      el('summary', { class: 'prof-summary', text: title }),
      el('div', { class: 'prof-body' }, ...kids),
    );
  }

  function snapshotText(x) {
    if (!x) return '—';
    const STATUS_VI = { locked: 'đang khoá', trial: 'dùng thử', active: 'đang dùng' };
    const parts = [x.plan === 'pro' ? 'Pro' : 'Free', STATUS_VI[x.status] || x.status];
    if (x.plan === 'pro') parts.push(x.plan_ends_at ? `đến ${fmtDay(x.plan_ends_at)}` : 'không thời hạn');
    else if (x.trial_ends_at) parts.push(`thử đến ${fmtDay(x.trial_ends_at)}`);
    return parts.join(' · ');
  }

  function planBadges(s) {
    const out = [];
    if (s.status === 'locked') out.push(el('span', { class: 'badge bad', text: 'Đang khoá' }));
    if (s.plan === 'pro') {
      out.push(el('span', { class: 'badge info', text: s.plan_ends_at ? `Pro đến ${fmtDay(s.plan_ends_at)}` : 'Pro không thời hạn' }));
    } else {
      out.push(el('span', { class: 'badge', text: s.trial_ends_at ? `Dùng thử đến ${fmtDay(s.trial_ends_at)}` : 'Dùng thử' }));
    }
    const left = daysUntil(s.plan === 'pro' ? s.plan_ends_at : s.trial_ends_at);
    if (s.notice === 'trial_expired') out.push(el('span', { class: 'badge bad', text: left !== null && -left >= 1 ? `Hết thử ${fmtN(-left)}N` : 'Vừa hết thử' }));
    else if (s.notice === 'trial_ending') out.push(el('span', { class: 'badge warn', text: `Còn ${fmtN(Math.max(left || 0, 0))}N thử` }));
    else if (s.notice === 'pro_expired') out.push(el('span', { class: 'badge bad', text: 'Pro hết hạn' }));
    else if (s.notice === 'pro_ending') out.push(el('span', { class: 'badge warn', text: `Pro còn ${fmtN(Math.max(left || 0, 0))}N` }));
    return out;
  }

  function deltaBadge(cur, prev) {
    cur = Number(cur || 0); prev = Number(prev || 0);
    if (prev <= 0 && cur <= 0) return null;
    if (prev <= 0) return el('span', { class: 'ov-delta up small', text: 'Mới' });
    if (cur === prev) return el('span', { class: 'muted small', text: '0%' });
    const raw = ((cur - prev) / prev) * 100;
    const pct = Math.round(Math.abs(raw));
    return el('span', {
      class: `ov-delta ${raw > 0 ? 'up' : 'down'} small`,
      text: `${raw > 0 ? '▲' : '▼'}${pct < 1 ? '<1' : fmtN(pct)}%`,
    });
  }

  function setNavBadge(id, count) {
    const node = $(id);
    if (!node) return;
    const n = Number(count || 0);
    if (n > 0) {
      node.textContent = n > 99 ? '99+' : String(n);
      node.hidden = false;
    } else {
      node.textContent = '';
      node.hidden = true;
    }
  }

  // ── Giao diện Sáng / Tối ────────────────────────────────────────────────────
  function initTheme() {
    if (!isBrowser) return;
    try {
      const saved = localStorage.getItem(THEME_KEY);
      if (saved === 'light' || saved === 'dark') document.documentElement.dataset.theme = saved;
    } catch { /* bỏ qua */ }
  }

  function currentTheme() {
    const explicit = document.documentElement.dataset.theme;
    if (explicit === 'light' || explicit === 'dark') return explicit;
    return window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
  }

  function toggleTheme() {
    const next = currentTheme() === 'dark' ? 'light' : 'dark';
    document.documentElement.dataset.theme = next;
    try { localStorage.setItem(THEME_KEY, next); } catch { /* bỏ qua */ }
    toast(next === 'dark' ? 'Đã chuyển sang nền tối' : 'Đã chuyển sang nền sáng');
  }

  // ── Drawer, Confirm Modal, Form Modal ───────────────────────────────────────
  function closeDrawer() {
    if (!$('drawer')) return;
    $('drawer').hidden = true;
    document.body.classList.remove('drawer-open');
    clear($('drawer-body'));
    clear($('drawer-nav'));
    $('drawer-nav').hidden = true;
    clear($('drawer-head-left')).append(el('h2', { id: 'drawer-title', text: 'Chi tiết' }));
    state.activeTurnShortcut = null;
    state.profileStoreId = null;
    state.accountOpenId = null;
    if (state.lastFocusEl && typeof state.lastFocusEl.focus === 'function') {
      try { state.lastFocusEl.focus(); } catch { /* bỏ qua */ }
      state.lastFocusEl = null;
    }
  }

  function openDrawerPanel(titleText, bodyNodes, triggerEl, opts = {}) {
    if (triggerEl) state.lastFocusEl = triggerEl;
    const left = clear($('drawer-head-left'));
    if (opts.onBack) {
      left.append(el('button', { type: 'button', class: 'btn small', text: '← Quay lại', onclick: opts.onBack }));
    }
    left.append(el('h2', { id: 'drawer-title', text: titleText }));

    const nav = clear($('drawer-nav'));
    const navItems = (opts.navNodes || []).filter(Boolean);
    if (navItems.length) { nav.append(...navItems); nav.hidden = false; }
    else nav.hidden = true;

    clear($('drawer-body')).append(...bodyNodes.filter(Boolean));
    $('drawer').hidden = false;
    document.body.classList.add('drawer-open');
    if (!opts.keepFocus) $('drawer-close').focus();
  }

  let confirmAction = null;
  function closeConfirm() {
    if (!$('confirm-modal')) return;
    $('confirm-modal').hidden = true;
    confirmAction = null;
  }

  function askConfirm(title, desc, okLabel, onConfirm) {
    state.lastFocusEl = document.activeElement;
    $('confirm-title').textContent = title;
    $('confirm-desc').textContent = desc;
    $('confirm-ok').textContent = okLabel || 'Xác nhận';
    confirmAction = onConfirm;
    $('confirm-modal').hidden = false;
    $('confirm-ok').focus();
  }

  let formSubmit = null;
  let formGen = 0;
  let formSticky = false;
  let formReturnFocus = null;
  let formReturnStore = null;
  let lastReload = Promise.resolve();

  function setLastReload(p) { lastReload = p || Promise.resolve(); }

  function closeForm() {
    formGen += 1;
    formSticky = false;
    if (!$('form-modal')) return;
    $('form-modal').hidden = true;
    clear($('form-body'));
    $('form-error').hidden = true;
    formSubmit = null;
  }

  function openForm({ title, desc, fields, okLabel, danger, onSubmit, extra, sticky }) {
    formSticky = !!sticky;
    $('form-cancel').hidden = formSticky;
    formGen += 1;
    formReturnFocus = document.activeElement;
    const card = formReturnFocus && formReturnFocus.closest ? formReturnFocus.closest('[data-store-id]') : null;
    formReturnStore = card ? card.getAttribute('data-store-id') : null;
    $('form-title').textContent = title;
    $('form-desc').textContent = desc || '';
    $('form-desc').hidden = !desc;
    $('form-error').hidden = true;
    const ok = $('form-ok');
    ok.textContent = okLabel || 'Lưu';
    ok.disabled = false;
    ok.className = `btn ${danger ? 'danger' : 'primary'}`;
    const body = clear($('form-body'));
    for (const f of (fields || [])) {
      const id = `ff-${f.name}`;
      let input;
      if (f.type === 'checkbox') {
        input = el('input', { id, name: f.name, type: 'checkbox' });
        input.checked = !!f.value;
        body.append(el('label', { class: 'check-field', for: id, 'data-field': f.name }, input, el('span', { text: f.label })));
        continue;
      }
      if (f.type === 'textarea') {
        input = el('textarea', { id, name: f.name, maxlength: f.maxlength, rows: f.rows || 3, placeholder: f.placeholder });
        input.value = f.value || '';
      } else if (f.type === 'select') {
        input = el('select', { id, name: f.name }, ...f.options.map(([v, l]) => el('option', { value: v, text: l })));
        input.value = f.value || f.options[0][0];
      } else {
        input = el('input', {
          id, name: f.name, type: f.type || 'text', min: f.min, max: f.max, maxlength: f.maxlength,
          placeholder: f.placeholder, inputmode: f.type === 'number' ? 'numeric' : undefined,
          autocomplete: f.type === 'password' ? 'new-password' : 'off',
        });
        input.value = f.value == null ? '' : String(f.value);
      }
      if (f.onChange) input.addEventListener('change', () => f.onChange(input.value));
      body.append(el('div', { class: 'field', 'data-field': f.name },
        el('label', { for: id, text: f.label }),
        input,
        f.hint ? el('small', { class: 'muted', text: f.hint }) : null,
      ));
    }
    if (extra) body.append(...extra.filter(Boolean));
    formSubmit = onSubmit;
    $('form-modal').hidden = false;
    const first = body.querySelector('input, select, textarea');
    if (first) first.focus();
  }

  function formValues() {
    const out = {};
    for (const n of $('form-body').querySelectorAll('input, select, textarea')) {
      if (!n.name) continue;
      out[n.name] = n.type === 'checkbox' ? (n.checked ? '1' : '') : n.value.trim();
    }
    return out;
  }

  function restoreFocusAfterForm() {
    let target = formReturnFocus && document.body.contains(formReturnFocus) ? formReturnFocus : null;
    if (!target && !$('drawer').hidden) target = $('drawer-close');
    if (!target && formReturnStore) {
      target = [...document.querySelectorAll('[data-store-id] .st-name-btn')]
        .find((b) => b.closest('[data-store-id]').getAttribute('data-store-id') === formReturnStore) || null;
    }
    formReturnFocus = null;
    formReturnStore = null;
    if (target) try { target.focus(); } catch { /* bỏ qua */ }
  }

  // ── Quản lý vé JWT, RPC & Thoát sạch DOM ────────────────────────────────────
  function token() {
    try {
      const raw = sessionStorage.getItem(KEY);
      if (!raw) return null;
      const { jwt, exp } = JSON.parse(raw);
      if (!jwt || !exp || Date.now() > exp - 60000) {
        sessionStorage.removeItem(KEY);
        return null;
      }
      return jwt;
    } catch { return null; }
  }

  function logout(msg) {
    state.sessionGen += 1;
    try { sessionStorage.removeItem(KEY); } catch { /* bỏ qua */ }
    closeDrawer();
    closeConfirm();
    closeForm();
    const sheet = $('mobile-more-sheet');
    if (sheet) sheet.hidden = true;
    for (const fn of state.logoutHooks) { try { fn(); } catch { /* bỏ qua */ } }

    const idsToClear = [
      'ov-error', 'ov-todo', 'ov-k-rev', 'ov-k-ord', 'ov-k-act', 'ov-k-new', 'ov-rev-meta', 'ov-rev-chart',
      'ov-top', 'ov-funnel', 'ov-drop', 'ov-suggest', 'ov-new-meta', 'ov-new-chart', 'ov-week-meta', 'ov-week-chart',
      'ov-m-mrr', 'ov-m-cash', 'ov-m-lapsed', 'ov-m-trial', 'ov-m-error', 'ov-cohorts', 'st-owner-filter',
      'ov-conc', 'ov-care-error', 'ov-care-down', 'ov-care-new', 'ov-care-down-count', 'ov-care-new-count',
      'ov-h-cover', 'ov-h-meta', 'ov-h-chart', 'ov-h-versions', 'ov-h-err-sum', 'ov-h-errors', 'ov-h-sources',
      'st-list', 'ow-list', 'bm-stats', 'bm-list', 'bm-store-filter',
      'kn-error', 'kn-changelog', 'kn-packs', 'kn-modules', 'kn-cache', 'kn-caps', 'kn-quota-kpis', 'kn-quota-table',
      'pl-error', 'pl-kpis', 'pl-list', 'bl-section', 'sp-list', 'sp-filters', 'sp-accounts',
      'sys-error', 'sys-versions-list', 'sys-ann-list', 'sys-audit-list', 'sys-admins-list', 'sys-qr-locked',
    ];
    for (const id of idsToClear) clear($(id));
    for (const id of ['ov-error', 'ov-suggest-card', 'st-owner-filter', 'st-bulk-bar', 'pl-error', 'kn-error', 'bm-store-filter', 'sys-error', 'ow-multi-pill']) {
      if ($(id)) $(id).hidden = true;
    }
    for (const id of ['nav-badge-stores', 'nav-badge-plans', 'nav-badge-support', 'nav-badge-system']) {
      setNavBadge(id, 0);
    }
    for (const id of ['ov-drop-count', 'ov-suggest-count', 'ov-rev-sum', 'who-name', 'st-total', 'st-page', 'ow-page', 'bm-total', 'bm-page', 'pl-total', 'pl-page', 'sp-page', 'sys-audit-page']) {
      if ($(id)) $(id).textContent = '';
    }
    if ($('ov-updated')) $('ov-updated').textContent = 'Đang tải số liệu…';
    if ($('ov-suggest-card')) $('ov-suggest-card').open = false;
    if ($('who-avatar')) $('who-avatar').textContent = 'Q';
    for (const id of ['st-search', 'ow-search', 'pl-search', 'pl-contact', 'sp-search', 'sp-ticket-q', 'bm-search', 'kn-chunk-q', 'password']) {
      if ($(id)) $(id).value = '';
    }
    if ($('password')) $('password').type = 'password';
    if ($('pw-toggle')) {
      $('pw-toggle').classList.remove('showing');
      $('pw-toggle').setAttribute('aria-pressed', 'false');
      $('pw-toggle').setAttribute('aria-label', 'Hiện mật khẩu');
    }
    if ($('app')) $('app').hidden = true;
    if ($('login')) $('login').hidden = false;
    const errEl = $('login-error');
    if (errEl) { errEl.textContent = msg || ''; errEl.hidden = !msg; }
  }

  async function rpc(name, params) {
    const jwt = token();
    if (!jwt) {
      logout('Phiên làm việc đã hết hạn, vui lòng đăng nhập lại.');
      throw new Error('NO_TOKEN');
    }
    const gen = state.sessionGen;
    const r = await fetch(`${API}/rest/v1/rpc/${name}`, {
      method: 'POST',
      headers: {
        apikey: CFG.anonKey || '',
        Authorization: `Bearer ${jwt}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(params || {}),
    });
    if (gen !== state.sessionGen) throw new Error('NO_TOKEN');
    if (r.status === 401) {
      logout('Phiên làm việc đã hết hạn, vui lòng đăng nhập lại.');
      throw new Error('UNAUTHORIZED');
    }
    const data = await r.json().catch(() => null);
    if (gen !== state.sessionGen) throw new Error('NO_TOKEN');
    if (!r.ok || !data) throw new Error(`HTTP_${r.status}`);
    if (data.ok === false) {
      if (data.error === 'FORBIDDEN') logout('Tài khoản không có quyền quản trị.');
      throw new Error(data.error || 'ERROR');
    }
    return data;
  }

  // Cập nhật hash không làm giật lịch sử trình duyệt
  function syncUrlHash(tab, params) {
    if (!isBrowser) return;
    const next = buildHash(tab, params);
    if (location.hash !== next) history.replaceState(null, '', next);
  }

  function showTab(name, opts = {}) {
    if (!state.loaders[name]) name = 'overview';
    state.activeTab = name;
    for (const b of document.querySelectorAll('.tab[data-tab]')) {
      const active = b.dataset.tab === name;
      b.classList.toggle('on', active);
      b.setAttribute('aria-selected', String(active));
    }
    const moreBtn = $('mobile-more-btn');
    if (moreBtn) moreBtn.classList.toggle('on', ['boom', 'knowledge', 'system'].includes(name));
    const sheet = $('mobile-more-sheet');
    if (sheet) sheet.hidden = true;

    for (const s of document.querySelectorAll('.page')) {
      s.hidden = s.id !== `tab-${name}`;
    }
    if (!opts.keepHash) syncUrlHash(name, opts.params || {});
    try { localStorage.setItem(TAB_KEY, name); } catch { /* bỏ qua */ }
    window.scrollTo({ top: 0, behavior: 'instant' });
    state.loaders[name](opts.params || {});
  }

  // Nối sự kiện khung dùng chung khi chạy trên trình duyệt
  function bindCoreEvents() {
    if (!isBrowser) return;
    initTheme();
    loadIncludeTest();
    $('theme-toggle').addEventListener('click', toggleTheme);
    $('login-theme-toggle').addEventListener('click', toggleTheme);

    for (const cb of document.querySelectorAll('input[data-sync-test="1"]')) {
      cb.addEventListener('change', () => setIncludeTest(cb.checked, true));
    }

    $('confirm-cancel').addEventListener('click', () => {
      closeConfirm();
      if (state.lastFocusEl) try { state.lastFocusEl.focus(); } catch { /* bỏ qua */ }
    });
    $('confirm-modal').addEventListener('click', (e) => { if (e.target === $('confirm-modal')) closeConfirm(); });
    $('confirm-ok').addEventListener('click', async () => {
      const fn = confirmAction;
      closeConfirm();
      if (fn) await fn();
    });

    $('form-card').addEventListener('submit', async (ev) => {
      ev.preventDefault();
      if (!formSubmit) return;
      const mine = formGen;
      const ok = $('form-ok');
      ok.disabled = true;
      $('form-error').hidden = true;
      try {
        const msg = await formSubmit(formValues());
        if (mine !== formGen) return;
        if (msg) {
          $('form-error').textContent = msg;
          $('form-error').hidden = false;
          return;
        }
        closeForm();
        await lastReload.catch(() => {});
        if (mine + 1 === formGen) restoreFocusAfterForm();
      } finally {
        if (mine === formGen) ok.disabled = false;
      }
    });
    $('form-cancel').addEventListener('click', () => { closeForm(); restoreFocusAfterForm(); });
    $('form-modal').addEventListener('click', (e) => { if (e.target === $('form-modal') && !formSticky) { closeForm(); restoreFocusAfterForm(); } });

    $('drawer-close').addEventListener('click', closeDrawer);
    $('drawer').addEventListener('click', (e) => { if (e.target === $('drawer')) closeDrawer(); });

    // Màn đăng nhập
    $('pw-toggle').addEventListener('click', () => {
      const pw = $('password');
      const btn = $('pw-toggle');
      const showing = pw.type === 'password';
      pw.type = showing ? 'text' : 'password';
      btn.classList.toggle('showing', showing);
      btn.setAttribute('aria-pressed', String(showing));
      btn.setAttribute('aria-label', showing ? 'Ẩn mật khẩu' : 'Hiện mật khẩu');
    });

    $('login-form').addEventListener('submit', async (ev) => {
      ev.preventDefault();
      const username = $('username').value.trim();
      const password = $('password').value;
      const errEl = $('login-error');
      if (!username || !password) {
        errEl.textContent = 'Vui lòng nhập đầy đủ tên đăng nhập và mật khẩu.';
        errEl.hidden = false;
        return;
      }
      const btn = $('login-btn');
      const btnTxt = $('login-btn-text');
      btn.disabled = true;
      btn.classList.add('loading');
      btnTxt.textContent = 'Đang đăng nhập…';
      errEl.textContent = '';
      errEl.hidden = true;
      try {
        const r = await fetch('/api/auth/admin-jwt', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ username, password }),
        });
        const d = await r.json().catch(() => ({}));
        if (!r.ok || !d.admin_jwt) {
          errEl.textContent = r.status === 401
            ? 'Tên đăng nhập hoặc mật khẩu không đúng.'
            : (d.message || 'Tên đăng nhập hoặc mật khẩu không đúng.');
          errEl.hidden = false;
          return;
        }
        sessionStorage.setItem(KEY, JSON.stringify({
          jwt: d.admin_jwt,
          exp: Date.now() + (d.expires_in || 3600) * 1000,
        }));
        $('password').value = '';
        $('password').type = 'password';
        $('pw-toggle').classList.remove('showing');
        await start();
      } catch {
        errEl.textContent = 'Không kết nối được máy chủ. Vui lòng kiểm tra mạng.';
        errEl.hidden = false;
      } finally {
        btn.disabled = false;
        btn.classList.remove('loading');
        btnTxt.textContent = 'Đăng nhập';
      }
    });

    $('logout').addEventListener('click', () => logout(''));

    // Menu phụ trên điện thoại
    const sheet = $('mobile-more-sheet');
    const moreBtn = $('mobile-more-btn');
    if (moreBtn && sheet) {
      moreBtn.addEventListener('click', () => {
        sheet.hidden = !sheet.hidden;
        moreBtn.setAttribute('aria-expanded', String(!sheet.hidden));
      });
      $('mobile-more-close').addEventListener('click', () => {
        sheet.hidden = true;
        moreBtn.setAttribute('aria-expanded', 'false');
      });
      sheet.addEventListener('click', (e) => {
        if (e.target === sheet) { sheet.hidden = true; moreBtn.setAttribute('aria-expanded', 'false'); }
      });
      for (const item of sheet.querySelectorAll('[data-jump-tab]')) {
        item.addEventListener('click', () => showTab(item.getAttribute('data-jump-tab')));
      }
    }

    // Phím tắt Esc & Tab trap trong modal/drawer + phím chấm Boom
    document.addEventListener('keydown', (e) => {
      if (!$('form-modal').hidden) {
        if (e.key === 'Escape') { e.preventDefault(); if (!formSticky) { closeForm(); restoreFocusAfterForm(); } }
        else if (e.key === 'Tab') {
          const f = [...$('form-card').querySelectorAll('button:not(:disabled), input:not(:disabled), textarea:not(:disabled), select:not(:disabled)')].filter((n) => n.offsetParent);
          if (f.length) {
            const first = f[0], last = f[f.length - 1];
            if (e.shiftKey && (document.activeElement === first || !$('form-card').contains(document.activeElement))) { e.preventDefault(); last.focus(); }
            else if (!e.shiftKey && (document.activeElement === last || !$('form-card').contains(document.activeElement))) { e.preventDefault(); first.focus(); }
          }
        }
        return;
      }
      if (!$('confirm-modal').hidden) {
        if (e.key === 'Escape') { e.preventDefault(); closeConfirm(); }
        return;
      }
      if (sheet && !sheet.hidden && e.key === 'Escape') {
        e.preventDefault(); sheet.hidden = true; return;
      }
      if ($('drawer').hidden) return;
      if (e.key === 'Escape') { e.preventDefault(); closeDrawer(); return; }
      if (e.key === 'Tab') {
        const focusables = [...$('drawer').querySelectorAll('button:not(:disabled), input:not(:disabled), textarea:not(:disabled), select:not(:disabled), [tabindex]:not([tabindex="-1"])')];
        if (focusables.length) {
          const first = focusables[0], last = focusables[focusables.length - 1];
          if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
          else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
        }
        return;
      }
      if (!state.activeTurnShortcut) return;
      const tag = (document.activeElement && document.activeElement.tagName) || '';
      const inText = tag === 'TEXTAREA' || tag === 'INPUT';
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 's') { e.preventDefault(); state.activeTurnShortcut.save(); return; }
      if (inText || e.metaKey || e.ctrlKey || e.altKey) return;
      const k = e.key.toLowerCase();
      if (k === '1') { e.preventDefault(); state.activeTurnShortcut.pick('dung'); }
      else if (k === '2') { e.preventDefault(); state.activeTurnShortcut.pick('chua_dung'); }
      else if (k === '3') { e.preventDefault(); state.activeTurnShortcut.pick('sai'); }
      else if (k === 's') { e.preventDefault(); state.activeTurnShortcut.save(); }
      else if (k === 'j') { e.preventDefault(); state.activeTurnShortcut.step(1); }
      else if (k === 'k') { e.preventDefault(); state.activeTurnShortcut.step(-1); }
    });
  }

  async function refreshSidebarBadges() {
    try {
      const x = await rpc('admin_overview_extra_v1', { p_include_test: state.includeTest });
      const t = (x && x.todo) || {};
      const planUrgent = Number(t.trial_ending || 0) + Number(t.trial_expired || 0) + Number(t.pro_ending || 0) + Number(t.pro_expired || 0) + Number(t.follow_ups_due || 0) + Number(t.billing_pending || 0);
      const supUrgent = Number(t.support_open || 0) + Number(t.support_in_progress || 0);
      setNavBadge('nav-badge-plans', planUrgent);
      setNavBadge('nav-badge-support', supUrgent);
    } catch { /* bỏ qua — không chặn luồng chính */ }
  }

  async function start() {
    if (!token()) { logout(''); return; }
    try {
      const me = await rpc('admin_whoami_v1');
      const name = me.name || 'Quản trị';
      $('who-name').textContent = name;
      $('who-avatar').textContent = name.trim().charAt(0).toUpperCase() || 'Q';
    } catch { return; }
    $('login').hidden = true;
    $('app').hidden = false;
    const parsed = parseHash(location.hash);
    let initialTab = parsed.tab;
    if (!initialTab) {
      try { initialTab = localStorage.getItem(TAB_KEY) || 'overview'; } catch { initialTab = 'overview'; }
    }
    state.routeParams = parsed.params || {};
    showTab(initialTab, { keepHash: !!parsed.tab, params: parsed.params });
    refreshSidebarBadges();
  }

  const exported = {
    CFG, API, KEY, $, el, svgEl, clear,
    pad2, fmtN, fmtMoney, fmtMoneyShort, fmtPct, fmtShortDay, fmtDay, fmtD, ago, daysUntil,
    isoDay, vnToday, plusDays, endOfVnDay, nn, parseVnd,
    csvCell, buildCsv, downloadCsv, parseHash, buildHash, syncUrlHash,
    MODULE_NAMES, SOURCE_LABELS, PLATFORM_LABELS, ACTION_NAMES, ADMIN_ERR, adminErrText, isAuthErr,
    state, setIncludeTest, toast, emptyBox, errorBox, showSkeletons, telLink, kv, section,
    snapshotText, planBadges, deltaBadge, setNavBadge,
    openDrawerPanel, closeDrawer, askConfirm, closeConfirm, openForm, closeForm, setLastReload,
    token, logout, rpc, showTab, start, bindCoreEvents, refreshSidebarBadges,
  };

  if (isBrowser) window.QNAdmin = exported;
  if (typeof module !== 'undefined' && module.exports) module.exports = exported;
}(typeof window !== 'undefined' ? window : globalThis));
