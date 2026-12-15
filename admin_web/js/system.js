// Tab 7: Hệ thống & Kiểm toán (Phiên bản app · Thông báo nền tảng · Nhật ký kiểm toán · Đội ngũ & Bảo mật).
'use strict';

(function () {
  const QN = window.QNAdmin;
  const { $, el, clear, fmtN, fmtDay, fmtD, ago, nn,
          PLATFORM_LABELS, ACTION_NAMES, ADMIN_ERR, adminErrText, isAuthErr,
          rpc, toast, emptyBox, errorBox, showSkeletons, askConfirm, openForm, setLastReload,
          setNavBadge, logout, state } = QN;

  let sysSub = 'versions';
  const audit = { kind: 'all', offset: 0, limit: 30, total: 0 };

  const SEV_LABELS = { info: ['Thông tin', 'info'], warn: ['Cảnh báo', 'warn'], critical: ['Khẩn cấp', 'bad'] };
  const AUDIT_KIND_LABELS = { store: ['Quán', 'info'], support: ['Hỗ trợ', 'warn'], platform: ['Nền tảng', ''] };

  function setSystemSub(sub, skipLoad) {
    if (!['versions', 'announcements', 'audit', 'security'].includes(sub)) sub = 'versions';
    sysSub = sub;
    for (const b of document.querySelectorAll('#sys-subtabs .subtab')) {
      const on = b.dataset.sub === sub;
      b.classList.toggle('on', on);
      b.setAttribute('aria-selected', String(on));
    }
    for (const k of ['versions', 'announcements', 'audit', 'security']) {
      $(`sys-pane-${k}`).hidden = k !== sub;
    }
    if (state.activeTab === 'system') QN.syncUrlHash('system', sub === 'versions' ? {} : { sub });
    if (!skipLoad) loadCurrentSub();
  }

  function loadCurrentSub() {
    if (sysSub === 'versions') loadVersions();
    else if (sysSub === 'announcements') loadAnnouncements();
    else if (sysSub === 'audit') loadAudit();
    else loadSecurity();
  }

  // ── 7A: Phiên bản app (app_versions) ────────────────────────────────────────
  function actUpsertVersion(v) {
    const isEdit = !!v;
    openForm({
      title: isEdit ? `Sửa bản ${v.platform} ${v.version_name}` : 'Thêm phiên bản phát hành mới',
      desc: 'Bảng app_versions là nguồn sự thật duy nhất để app kiểm tra cập nhật.',
      fields: [
        { name: 'platform', label: 'Nền tảng', type: 'select', value: v ? v.platform : 'android',
          options: [['android', 'Android'], ['ios', 'iOS'], ['windows', 'Windows'], ['macos', 'macOS']] },
        { name: 'version_name', label: 'Số phiên bản (VD: 1.0.9)', type: 'text', value: v ? v.version_name : '' },
        { name: 'build_number', label: 'Số build (nguyên dương)', type: 'number', min: 1, value: v ? v.build_number : '' },
        { name: 'download_url', label: 'Đường dẫn tải (https://… hoặc /…)', type: 'text', value: v ? (v.download_url || '') : '' },
        { name: 'changelog', label: 'Nội dung thay đổi', type: 'textarea', rows: 3, maxlength: 2000, value: v ? (v.changelog || '') : '' },
        { name: 'is_force_update', label: 'Bắt buộc cập nhật (Force update)', type: 'checkbox', value: !!(v && v.is_force_update) },
      ],
      okLabel: isEdit ? 'Lưu thay đổi' : 'Công bố phiên bản',
      onSubmit: async (vals) => {
        const build = Number(vals.build_number);
        if (!vals.version_name || !/^\d+\.\d+\.\d+([+-][0-9A-Za-z.-]+)?$/.test(vals.version_name)) return ADMIN_ERR.BAD_VERSION;
        if (!Number.isInteger(build) || build < 1) return ADMIN_ERR.BAD_BUILD;
        try {
          await rpc('admin_app_version_upsert_v1', {
            p_id: v ? v.id : null, p_platform: vals.platform, p_version_name: vals.version_name,
            p_build_number: build, p_download_url: nn(vals.download_url), p_changelog: nn(vals.changelog),
            p_is_force_update: vals.is_force_update === '1',
          });
        } catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
        toast(isEdit ? 'Đã cập nhật phiên bản' : 'Đã thêm phiên bản mới');
        setLastReload(loadVersions());
        return null;
      },
    });
  }

  function actDeleteVersion(v) {
    askConfirm(
      `Xoá phiên bản ${PLATFORM_LABELS[v.platform] || v.platform} ${v.version_name} (${v.build_number})?`,
      'Chỉ xoá bản ghi nhập nhầm; app cũ đang chạy không bị ảnh hưởng.',
      'Xoá bản ghi',
      async () => {
        try { await rpc('admin_app_version_delete_v1', { p_id: v.id }); toast('Đã xoá phiên bản'); loadVersions(); }
        catch (err) { if (!isAuthErr(err)) toast(adminErrText(err)); }
      },
    );
  }

  async function loadVersions() {
    const box = $('sys-versions-list');
    showSkeletons(box, 3, 'h-row');
    try {
      const d = await rpc('admin_app_versions_list_v1');
      const rows = d.rows || [];
      clear(box);
      if (!rows.length) { box.append(emptyBox('Chưa có bản ghi app_versions', 'Bấm "+ Thêm phiên bản" để khởi tạo.')); return; }
      box.append(el('table', { class: 'ov-table' },
        el('thead', {}, el('tr', {},
          el('th', { scope: 'col', text: 'Nền tảng' }),
          el('th', { scope: 'col', text: 'Phiên bản / Build' }),
          el('th', { scope: 'col', text: 'Ghi chú phát hành & Link tải' }),
          el('th', { scope: 'col', text: 'Ngày tạo' }),
          el('th', { scope: 'col' }, el('span', { class: 'ov-sr', text: 'Thao tác' })))),
        el('tbody', {}, ...rows.map((v) => el('tr', {},
          el('td', { 'data-label': 'Nền tảng' }, el('span', { class: 'badge info', text: PLATFORM_LABELS[v.platform] || v.platform })),
          el('td', { 'data-label': 'Phiên bản' },
            el('b', { class: 'num', text: `${v.version_name} (${fmtN(v.build_number)})` }),
            v.is_force_update ? el('div', {}, el('span', { class: 'badge bad', text: 'Bắt buộc cập nhật' })) : null),
          el('td', { 'data-label': 'Chi tiết' },
            el('div', { class: 'small prof-pre', text: v.changelog || '—' }),
            v.download_url ? el('div', { class: 'small muted code-text', text: v.download_url }) : null),
          el('td', { 'data-label': 'Ngày tạo', class: 'small muted num', text: fmtDay(v.created_at) }),
          el('td', { class: 'ov-td-act' },
            el('button', { type: 'button', class: 'btn small', text: 'Sửa', onclick: () => actUpsertVersion(v) }),
            el('button', { type: 'button', class: 'btn small danger', text: 'Xoá', onclick: () => actDeleteVersion(v) })),
        )))));
    } catch (err) {
      if (isAuthErr(err)) return;
      clear(box).append(errorBox('Không tải được bảng phiên bản (cần áp migration nâng cấp v1).', loadVersions));
    }
  }

  // ── 7B: Thông báo nền tảng (platform_announcements) ─────────────────────────
  function actUpsertAnnouncement(a) {
    const isEdit = !!a;
    openForm({
      title: isEdit ? 'Sửa thông báo nền tảng' : 'Tạo thông báo nền tảng',
      desc: 'Quản lý nội dung thông báo bảo trì, ra mắt tính năng hoặc nhắc mốc chung cho hệ thống.',
      fields: [
        { name: 'title', label: 'Tiêu đề (2–120 ký tự)', type: 'text', maxlength: 120, value: a ? a.title : '' },
        { name: 'severity', label: 'Mức độ', type: 'select', value: a ? a.severity : 'info',
          options: [['info', 'Thông tin'], ['warn', 'Cảnh báo'], ['critical', 'Khẩn cấp']] },
        { name: 'body', label: 'Nội dung (2–1000 ký tự)', type: 'textarea', rows: 4, maxlength: 1000, value: a ? a.body : '' },
        { name: 'is_active', label: 'Đang kích hoạt', type: 'checkbox', value: a ? !!a.is_active : true },
      ],
      okLabel: isEdit ? 'Lưu thông báo' : 'Tạo thông báo',
      onSubmit: async (vals) => {
        if (vals.title.length < 2) return ADMIN_ERR.BAD_TITLE;
        if (vals.body.length < 2) return ADMIN_ERR.BAD_BODY;
        try {
          await rpc('admin_announcement_upsert_v1', {
            p_id: a ? a.id : null, p_title: vals.title, p_body: vals.body,
            p_severity: vals.severity, p_is_active: vals.is_active === '1',
          });
        } catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
        toast(isEdit ? 'Đã cập nhật thông báo' : 'Đã tạo thông báo');
        setLastReload(loadAnnouncements());
        return null;
      },
    });
  }

  async function toggleAnnouncement(a) {
    try {
      await rpc('admin_announcement_toggle_v1', { p_id: a.id, p_is_active: !a.is_active });
      toast(!a.is_active ? 'Đã bật thông báo' : 'Đã tắt thông báo');
      loadAnnouncements();
    } catch (err) { if (!isAuthErr(err)) toast(adminErrText(err)); }
  }

  async function loadAnnouncements() {
    const box = $('sys-ann-list');
    showSkeletons(box, 2, 'h-row');
    try {
      const d = await rpc('admin_announcements_list_v1');
      const rows = d.rows || [];
      clear(box);
      if (!rows.length) { box.append(emptyBox('Chưa có thông báo nào', 'Bấm "+ Tạo thông báo" để soạn thông báo nền tảng.')); return; }
      for (const a of rows) {
        const [sl, sc] = SEV_LABELS[a.severity] || [a.severity, ''];
        box.append(el('article', { class: 'turn-card pl-card pl-card-split' },
          el('div', { class: 'pl-card-main' },
            el('div', { class: 'turn-badges' },
              el('span', { class: `badge ${sc}`, text: sl }),
              el('span', { class: `badge ${a.is_active ? 'good' : ''}`, text: a.is_active ? 'Đang bật' : 'Đang tắt' }),
              el('span', { class: 'small muted', text: `${fmtD(a.updated_at)}${a.author ? ` · ${a.author}` : ''}` })),
            el('strong', { text: a.title }),
            el('div', { class: 'small prof-pre muted', text: a.body })),
          el('div', { class: 'pl-card-side' },
            el('div', { class: 'st-row-actions' },
              el('button', { type: 'button', class: 'btn small', text: a.is_active ? 'Tắt' : 'Bật', onclick: () => toggleAnnouncement(a) }),
              el('button', { type: 'button', class: 'btn small', text: 'Sửa', onclick: () => actUpsertAnnouncement(a) }))),
        ));
      }
    } catch (err) {
      if (isAuthErr(err)) return;
      clear(box).append(errorBox('Không tải được danh sách thông báo (cần áp migration nâng cấp v1).', loadAnnouncements));
    }
  }

  // ── 7C: Nhật ký kiểm toán tổng hợp (Audit Feed) ─────────────────────────────
  function paintAuditChips() {
    for (const c of document.querySelectorAll('#sys-audit-filters .chip')) {
      const on = c.dataset.f === audit.kind;
      c.classList.toggle('on', on);
      c.setAttribute('aria-pressed', String(on));
    }
  }

  async function loadAudit() {
    paintAuditChips();
    const box = $('sys-audit-list');
    showSkeletons(box, 5, 'h-row');
    try {
      const d = await rpc('admin_audit_feed_v1', { p_kind: audit.kind, p_limit: audit.limit, p_offset: audit.offset });
      const rows = d.rows || [];
      audit.total = Number(d.total || 0);
      clear(box);
      if (!rows.length) {
        box.append(emptyBox('Chưa có bản ghi kiểm toán', 'Mọi thao tác quản trị trên quán, hỗ trợ và hệ thống sẽ lưu tại đây.'));
      } else {
        box.append(el('div', { class: 'timeline' }, ...rows.map((r) => {
          const [kl, kc] = AUDIT_KIND_LABELS[r.kind] || [r.kind, ''];
          const detailBits = [r.note];
          if (r.meta && typeof r.meta === 'object') {
            if (r.meta.days) detailBits.push(`${r.meta.days} ngày (cập nhật ${r.meta.updated ?? r.meta.changed ?? 0})`);
            if (r.meta.version) detailBits.push(`bản ${r.meta.version}`);
            if (r.meta.title && !r.note) detailBits.push(r.meta.title);
          }
          return el('div', { class: 'tl-item' },
            el('div', { class: 'tl-meta' },
              el('span', { text: fmtD(r.created_at) }),
              el('span', { class: `badge ${kc}`, text: kl }),
              el('span', { text: r.actor || 'Quản trị' })),
            el('div', { class: 'tl-title', text: `${ACTION_NAMES[r.action] || r.action} — ${r.target_name || r.target_id || ''}` }),
            detailBits.filter(Boolean).length ? el('div', { class: 'tl-detail prof-pre', text: detailBits.filter(Boolean).join(' · ') }) : null);
        })));
      }
      $('sys-audit-page').textContent = audit.total ? `${fmtN(audit.offset + 1)}–${fmtN(Math.min(audit.offset + audit.limit, audit.total))} / ${fmtN(audit.total)}` : '0 / 0';
      $('sys-audit-prev').disabled = audit.offset === 0;
      $('sys-audit-next').disabled = audit.offset + audit.limit >= audit.total;
    } catch (err) {
      if (isAuthErr(err)) return;
      clear(box).append(errorBox('Không tải được nhật ký kiểm toán (cần áp migration nâng cấp v1).', loadAudit));
    }
  }

  // ── 7D: Đội ngũ quản trị, QR chống spam & Đổi mật khẩu cá nhân ─────────────
  function actChangeMyPassword() {
    openForm({
      title: 'Đổi mật khẩu quản trị của tôi',
      desc: 'Mật khẩu mới tối thiểu 10 ký tự. Sau khi đổi thành công, mọi phiên đăng nhập cũ sẽ tự động đăng xuất để đảm bảo an toàn.',
      fields: [
        { name: 'old_pw', label: 'Mật khẩu hiện tại', type: 'password' },
        { name: 'new_pw', label: 'Mật khẩu mới (≥ 10 ký tự)', type: 'password' },
        { name: 'confirm_pw', label: 'Nhập lại mật khẩu mới', type: 'password' },
      ],
      okLabel: 'Đổi mật khẩu',
      danger: true,
      onSubmit: async (vals) => {
        if (!vals.old_pw) return 'Vui lòng nhập mật khẩu hiện tại.';
        if (vals.new_pw.length < 10) return ADMIN_ERR.PASSWORD_TOO_SHORT;
        if (vals.new_pw !== vals.confirm_pw) return 'Mật khẩu nhập lại chưa khớp.';
        try {
          await rpc('admin_change_my_password_v1', { p_old_password: vals.old_pw, p_new_password: vals.new_pw });
        } catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
        setTimeout(() => logout('Đã đổi mật khẩu thành công. Vui lòng đăng nhập lại bằng mật khẩu mới.'), 100);
        return null;
      },
    });
  }

  async function loadSecurity() {
    showSkeletons($('sys-admins-list'), 2, 'h-row');
    showSkeletons($('sys-qr-locked'), 2, 'h-row');
    try {
      const d = await rpc('admin_system_overview_v1');
      const admins = d.admins || [];
      clear($('sys-admins-list')).append(...(admins.length ? admins.map((a) => el('div', { class: 'prof-row' },
        el('div', {},
          el('b', { text: a.display_name || a.username }),
          el('div', { class: 'small muted', text: `@${a.username} · đăng nhập gần nhất ${a.last_login_at ? ago(a.last_login_at) : 'chưa rõ'}` })),
        el('span', { class: `badge ${a.disabled ? 'bad' : 'good'}`, text: a.disabled ? 'Đã khoá' : 'Hoạt động' }),
      )) : [el('p', { class: 'muted small', text: 'Không có tài khoản quản trị.' })]));

      const qrs = d.qr_locked || [];
      setNavBadge('nav-badge-system', qrs.length);
      clear($('sys-qr-locked')).append(...(qrs.length ? qrs.map((q) => el('div', { class: 'prof-row' },
        el('div', {},
          el('b', { text: `${q.store_name || 'Quán'}${q.store_code ? ` (${q.store_code})` : ''}` }),
          el('div', { class: 'small muted', text: `${q.type} · khoá lúc ${fmtD(q.locked_at)} (${q.locked_reason || 'flood'})` })),
        el('button', { type: 'button', class: 'btn small', text: 'Hồ sơ quán', onclick: (ev) => window.QNStores.openStoreDetail({ id: q.store_id, name: q.store_name }, ev.currentTarget) }),
      )) : [emptyBox('Không có kênh QR nào bị khoá spam', 'Hệ thống chống phá QR hoạt động ổn định.')]));
    } catch (err) {
      if (isAuthErr(err)) return;
      clear($('sys-admins-list')).append(errorBox('Không tải được thông tin bảo mật (cần áp migration nâng cấp v1).', loadSecurity));
      clear($('sys-qr-locked'));
    }
  }

  state.loaders.system = async (params) => {
    if (params && params.sub) setSystemSub(params.sub, true);
    loadCurrentSub();
  };

  for (const b of document.querySelectorAll('#sys-subtabs .subtab')) {
    b.addEventListener('click', () => setSystemSub(b.dataset.sub));
  }
  for (const c of document.querySelectorAll('#sys-audit-filters .chip')) {
    c.addEventListener('click', () => { audit.kind = c.dataset.f; audit.offset = 0; loadAudit(); });
  }
  $('sys-refresh').addEventListener('click', loadCurrentSub);
  $('sys-add-version').addEventListener('click', () => actUpsertVersion(null));
  $('sys-add-ann').addEventListener('click', () => actUpsertAnnouncement(null));
  $('sys-change-pw').addEventListener('click', actChangeMyPassword);
  $('sys-audit-prev').addEventListener('click', () => { audit.offset = Math.max(0, audit.offset - audit.limit); loadAudit(); });
  $('sys-audit-next').addEventListener('click', () => { audit.offset += audit.limit; loadAudit(); });

  state.logoutHooks.push(() => {
    sysSub = 'versions';
    audit.kind = 'all'; audit.offset = 0; audit.total = 0;
    setSystemSub('versions', true);
  });
}());
