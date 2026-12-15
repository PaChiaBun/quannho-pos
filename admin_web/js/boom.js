// Tab 5 (Boom: Hội thoại & Chấm điểm) + Tab 6 (Boom: Đã dạy, Bộ nhớ câu mẫu CRUD & Hạn mức chi phí).
'use strict';

(function () {
  const QN = window.QNAdmin;
  const { $, el, svgEl, clear, fmtN, fmtD, vnToday, nn, downloadCsv,
          ADMIN_ERR, adminErrText, isAuthErr, rpc, toast, emptyBox, errorBox, showSkeletons,
          openDrawerPanel, openForm, setLastReload, token, logout, API, CFG, state } = QN;

  const bm = { filter: 'all', search: '', offset: 0, limit: 30, store: null, rows: [], total: 0 };
  let bmTimer = null;
  let knLastKnowledge = null;

  const VERDICT = { dung: ['Đúng', 'good', '1'], chua_dung: ['Chưa đúng', 'warn', '2'], sai: ['Sai', 'bad', '3'] };
  const CACHE_KIND_NAMES = { guide: 'Hướng dẫn', advice: 'Tư vấn' };
  const CACHE_STATUS_NAMES = { approved: 'Đang dùng', retired: 'Đã gỡ' };

  function toolLabel(t) {
    let s = String(t || '');
    if (s.startsWith('app:')) s = s.slice(4);
    if (s.startsWith('boom_tu_choi') || s === 'boom_khong_quyen') return 'Từ chối';
    if (s.startsWith('cache')) return 'Bộ nhớ đã duyệt';
    if (s.startsWith('answer:')) return 'Hướng dẫn (GPT)';
    if (s.startsWith('advice:')) {
      return s.includes('chuoi') ? 'So sánh chi nhánh'
        : s.includes('module') ? 'Số các mục'
        : s.includes('so_lieu') ? 'Tư vấn + số liệu'
        : 'Tư vấn';
    }
    if (s.startsWith('huong_dan')) return 'Hướng dẫn nguyên văn';
    if (/summary|products|stock|shift|revenue|comparison/.test(s)) return 'Số liệu nhanh';
    return s || 'App tự trả';
  }

  function bmStatCard(val, label, sub) {
    return el('div', { class: 'bm-stat' },
      el('div', { class: 'v', text: val }),
      el('div', { class: 'k', text: label }),
      sub ? el('div', { class: 'sub', text: sub }) : null,
    );
  }

  function paintBmChips() {
    for (const c of document.querySelectorAll('#bm-filters .chip')) {
      const on = c.dataset.f === bm.filter;
      c.classList.toggle('on', on);
      c.setAttribute('aria-pressed', String(on));
    }
  }

  state.loaders.boom = async () => {
    paintBmChips();
    const days = Number($('bm-range').value);
    const sf = $('bm-store-filter');
    clear(sf);
    if (bm.store) {
      sf.hidden = false;
      sf.append(
        el('span', { text: `Đang lọc hội thoại của quán: ${bm.store.name}` }),
        el('button', { type: 'button', class: 'btn small', text: 'Bỏ lọc quán ✕', onclick: () => { bm.store = null; bm.offset = 0; state.loaders.boom(); } }),
      );
    } else sf.hidden = true;

    if (!bm.rows.length) showSkeletons($('bm-list'), 4, 'h-row');
    try {
      const [stats, d] = await Promise.all([
        rpc('admin_boom_stats_v1', { p_days: days }),
        rpc('admin_boom_turns_v1', {
          p_store: bm.store ? bm.store.id : null,
          p_from: new Date(Date.now() - days * 86400000).toISOString(),
          p_to: null,
          p_filter: bm.filter,
          p_search: bm.search || null,
          p_limit: bm.limit,
          p_offset: bm.offset,
        }),
      ]);

      const rv = stats.reviewed || {};
      const reviewedSum = Number(rv.dung || 0) + Number(rv.chua_dung || 0) + Number(rv.sai || 0);
      clear($('bm-stats')).append(
        bmStatCard(fmtN(stats.turns), 'Lượt hỏi', `${fmtN(stats.gpt_turns || 0)} qua GPT`),
        bmStatCard(fmtN(stats.stores), 'Quán hỏi Boom', `Trong ${days} ngày`),
        bmStatCard(`${fmtN(stats.up)} / ${fmtN(stats.down)}`, 'Đánh giá 👍 / 👎', stats.down > 0 ? 'Cần rà câu bị 👎' : 'Chưa có 👎'),
        bmStatCard(fmtN(stats.unanswered), 'Chưa trả lời được', `Từ chối: ${fmtN(stats.blocked)}`),
        bmStatCard(`$${Number(stats.cost_usd || 0).toFixed(3)}`, 'Chi phí OpenAI', stats.errors ? `Lỗi: ${fmtN(stats.errors)}` : '0 lỗi máy chủ'),
        bmStatCard(fmtN(reviewedSum), 'Đã chấm điểm', `Đúng ${rv.dung || 0} · Sai ${rv.sai || 0} · Dạy ${rv.teach || 0}`),
      );

      bm.rows = d.rows || [];
      bm.total = Number(d.total || 0);
      $('bm-total').textContent = `${fmtN(bm.total)} lượt`;

      const list = clear($('bm-list'));
      if (!bm.rows.length) {
        list.append(emptyBox('Chưa có hội thoại phù hợp', 'Thử mở rộng khoảng thời gian hoặc đổi bộ lọc kiểm duyệt.'));
      }
      for (const t of bm.rows) {
        const v = VERDICT[t.verdict];
        const preview = String(t.answer_preview || '') + (t.answer_len > 400 ? '…' : '');
        list.append(el('button', { type: 'button', class: 'turn-card', onclick: (ev) => openTurn(t.id, ev.currentTarget) },
          el('div', { class: 'turn-top' },
            el('div', { class: 'turn-badges' },
              el('span', { class: 'badge info', text: toolLabel(t.tool) }),
              el('span', { class: 'badge', text: t.source === 'app' ? 'App tự trả' : 'Qua máy chủ' }),
              t.rating === 'down' ? el('span', { class: 'badge bad', text: '👎 Khách chê' })
                : t.rating === 'up' ? el('span', { class: 'badge good', text: '👍 Khách khen' }) : null,
              v ? el('span', { class: `badge ${v[1]}`, text: `Chấm: ${v[0]}` }) : null,
              t.needs_teaching ? el('span', { class: 'badge warn', text: 'Cần dạy lại' }) : null),
            el('span', { class: 'turn-meta', text: `${t.store_name || ''} · ${t.user_name || ''} · ${fmtD(t.created_at)} ›` })),
          el('div', { class: 'turn-q', text: t.question || '(trống)' }),
          el('div', { class: 'turn-a', text: preview || '(không có nội dung trả lời)' }),
        ));
      }

      $('bm-page').textContent = bm.total ? `${fmtN(bm.offset + 1)}–${fmtN(Math.min(bm.offset + bm.limit, bm.total))} / ${fmtN(bm.total)}` : '0 / 0';
      $('bm-prev').disabled = bm.offset === 0;
      $('bm-next').disabled = bm.offset + bm.limit >= bm.total;
    } catch (err) {
      if (isAuthErr(err)) return;
      clear($('bm-list')).append(errorBox('Không tải được danh sách hội thoại Boom.', () => state.loaders.boom()));
    }
  };

  async function openTurn(id, triggerEl, keepFocus = false) {
    let d;
    try { d = await rpc('admin_boom_turn_v1', { p_id: id }); }
    catch { toast('Không mở được chi tiết lượt hỏi'); return; }
    const t = d.turn || {};
    const l = d.log;
    const rv = d.review || {};
    let verdict = rv.verdict || null;
    const idx = bm.rows.findIndex((r) => r.id === id);
    const stepTurn = (delta) => {
      if (idx < 0) return;
      const nextRow = bm.rows[idx + delta];
      if (nextRow) openTurn(nextRow.id, null, true);
    };

    const prevBtn = el('button', { type: 'button', class: 'btn small', text: '↑ Trước (K)', disabled: idx <= 0, onclick: () => stepTurn(-1) });
    const nextBtn = el('button', { type: 'button', class: 'btn small', text: '↓ Sau (J)', disabled: idx < 0 || idx >= bm.rows.length - 1, onclick: () => stepTurn(1) });
    const note = el('textarea', { placeholder: 'Ghi chú kiểm duyệt (Boom sai ở đâu, thiếu ý gì, nên trả lời mẫu thế nào)…', 'aria-label': 'Ghi chú chấm điểm' });
    note.value = rv.note || '';

    const teachInput = el('input', { type: 'checkbox', id: 'turn-teach-chk' });
    teachInput.checked = !!rv.needs_teaching;
    const teachSwitch = el('label', { class: 'switch', for: 'turn-teach-chk' },
      teachInput,
      el('span', { class: 'switch-track', 'aria-hidden': 'true' }, el('span', { class: 'switch-thumb' })),
      el('span', { class: 'switch-label', text: 'Cần dạy lại Boom câu này' }),
    );

    const vbox = el('div', { class: 'verdict-grid', role: 'group', 'aria-label': 'Chọn mức chấm điểm' });
    const paintVerdicts = () => {
      for (const b of vbox.children) {
        const on = b.dataset.v === verdict;
        b.classList.toggle('on', on);
        b.setAttribute('aria-pressed', String(on));
      }
    };
    const pickVerdict = (key) => { verdict = verdict === key ? null : key; paintVerdicts(); };
    for (const [k, [label, cls, numKey]] of Object.entries(VERDICT)) {
      const b = el('button', { type: 'button', class: `verdict-btn ${cls}`, onclick: () => pickVerdict(k) },
        el('span', { class: 'kbd', text: numKey }), el('span', { text: label }));
      b.dataset.v = k;
      vbox.append(b);
    }
    paintVerdicts();

    let saving = false;
    const saveBtn = el('button', {
      type: 'button', class: 'btn primary', text: 'Lưu chấm (S)',
      onclick: async () => {
        if (saving) return;
        saving = true; saveBtn.disabled = true;
        try {
          await rpc('admin_boom_review_v1', { p_id: id, p_verdict: verdict, p_note: note.value, p_needs_teaching: teachInput.checked });
          toast('Đã lưu chấm điểm');
          state.loaders.boom();
        } catch { toast('Không lưu được chấm điểm'); }
        finally { saving = false; saveBtn.disabled = false; }
      },
    });

    state.activeTurnShortcut = { pick: pickVerdict, save: () => saveBtn.click(), step: stepTurn };

    const chatThread = el('div', { class: 'chat-thread' },
      el('div', { class: 'chat-msg user' },
        el('div', { class: 'chat-sender', text: `${t.user_name || 'Người hỏi'} · ${t.store_name || ''} · ${fmtD(t.created_at)}` }),
        el('div', { class: 'bubble', text: t.question || '(trống)' })),
      el('div', { class: 'chat-msg bot' },
        el('div', { class: 'chat-sender', text: `Bé Boom · ${toolLabel(t.tool)} · ${t.source === 'app' ? 'App tự trả' : 'Qua máy chủ'}` }),
        el('div', { class: 'bubble', text: t.answer || '(không có câu trả lời)' }),
        l && l.rating ? el('span', {
          class: `badge ${l.rating === 'up' ? 'good' : 'bad'}`,
          text: `Khách đánh giá ${l.rating === 'up' ? '👍' : '👎'}${l.rating_reason ? ` — ${l.rating_reason}` : ''}`,
        }) : null));

    const chunksBox = d.chunks && d.chunks.length
      ? el('div', { class: 'card' },
        el('div', { class: 'small muted', text: 'Bài hướng dẫn Boom đã tham chiếu:' }),
        el('div', { class: 'turn-badges' },
          ...d.chunks.map((c) => el('button', { type: 'button', class: 'chip', text: `${c.module} › ${c.title}`, onclick: () => openChunk(c.id, null, id) }))))
      : null;

    const telemetryBox = l
      ? el('div', { class: 'kv-grid' },
        QN.kv('Trạng thái', l.status || '—'),
        QN.kv('Mô hình', l.model || '—'),
        QN.kv('Token vào / ra', `${fmtN(l.input_tokens)} / ${fmtN(l.output_tokens)}`),
        QN.kv('Chi phí & Tốc độ', `$${Number(l.cost_usd || 0).toFixed(5)}`, l.latency_ms ? `${(l.latency_ms / 1000).toFixed(1)} giây` : ''))
      : el('p', { class: 'caps-note', text: 'Câu hỏi được ứng dụng tự trả lời trực tiếp trên thiết bị (0 token).' });

    const reviewCard = el('div', { class: 'card' },
      el('div', { class: 'card-head' }, el('h3', { text: 'Chấm điểm câu trả lời' })),
      vbox, note,
      el('div', { class: 'review-actions' }, teachSwitch, saveBtn),
      el('p', { class: 'kbd-hint', text: 'Phím tắt: 1 Đúng · 2 Chưa đúng · 3 Sai · S Lưu · J/K Lượt sau/trước · Esc Đóng' }),
    );

    openDrawerPanel('Chi tiết lượt hỏi', [chatThread, chunksBox, telemetryBox, reviewCard], triggerEl, { navNodes: [prevBtn, nextBtn], keepFocus });
  }

  async function openChunk(chunkId, triggerEl, returnTurnId = null) {
    try {
      const d = await rpc('admin_boom_chunk_v1', { p_id: chunkId });
      const c = d.chunk || {};
      state.activeTurnShortcut = null;
      openDrawerPanel(c.title || 'Đoạn hướng dẫn', [
        el('div', { class: 'turn-badges' },
          el('span', { class: 'badge info', text: c.module_name || 'Hướng dẫn' }),
          el('span', { class: 'badge code', text: c.id || chunkId })),
        el('div', { class: 'card' }, el('pre', { class: 'prompt', text: c.text || '(trống)' })),
      ], triggerEl, { onBack: returnTurnId ? () => openTurn(returnTurnId, null, true) : null });
    } catch { toast('Không mở được đoạn hướng dẫn'); }
  }

  // ── TAB 6: BOOM ĐÃ DẠY & HẠN MỨC ────────────────────────────────────────────
  function actUpsertCache(entry) {
    const isEdit = !!entry;
    openForm({
      title: isEdit ? 'Sửa câu trả lời mẫu' : 'Thêm câu trả lời mẫu (0 token)',
      desc: 'Các cách hỏi ngăn cách bằng dấu xuống dòng. Loại "Hướng dẫn" cần mã đoạn hướng dẫn (vd: quan-ly-ban#tach-bill) để tự khớp mã băm.',
      fields: [
        {
          name: 'kind', label: 'Loại câu mẫu', type: 'select', value: entry ? entry.kind : 'advice',
          options: [['advice', 'Tư vấn kinh doanh'], ['guide', 'Hướng dẫn ứng dụng']],
          onChange: (val) => {
            const box = $('form-body').querySelector('[data-field="chunk_ids"]');
            if (box) box.hidden = val !== 'guide';
          },
        },
        { name: 'status', label: 'Trạng thái', type: 'select', value: entry ? entry.status : 'approved',
          options: [['approved', 'Đang dùng (approved)'], ['retired', 'Đã gỡ (retired)']] },
        { name: 'questions', label: 'Các cách hỏi (mỗi dòng 1 câu)', type: 'textarea', rows: 3, value: entry ? (entry.questions || []).join('\n') : '' },
        { name: 'chunk_ids', label: 'Mã đoạn hướng dẫn (ngăn cách dấu phẩy)', type: 'text', value: entry ? (entry.chunk_ids || []).join(', ') : '', placeholder: 'quan-ly-ban#tach-bill' },
        { name: 'answer', label: 'Câu trả lời chuẩn (dùng {goi} cho danh xưng)', type: 'textarea', rows: 4, maxlength: 2000, value: entry ? entry.answer : '' },
        { name: 'note', label: 'Ghi chú (tuỳ chọn)', type: 'text', maxlength: 500, value: entry ? (entry.note || '') : '' },
      ],
      okLabel: isEdit ? 'Lưu thay đổi' : 'Duyệt & lưu mẫu',
      onSubmit: async (v) => {
        const qs = v.questions.split(/\r?\n/).map((x) => x.trim()).filter(Boolean);
        if (!qs.length) return ADMIN_ERR.BAD_QUESTIONS;
        if (!v.answer) return ADMIN_ERR.BAD_ANSWER;
        const cids = v.kind === 'guide' ? v.chunk_ids.split(',').map((x) => x.trim()).filter(Boolean) : [];
        if (v.kind === 'guide' && !cids.length) return ADMIN_ERR.CHUNKS_REQUIRED;
        try {
          await rpc('admin_boom_cache_upsert_v1', {
            p_id: entry ? entry.id : null, p_kind: v.kind, p_questions: qs, p_answer: v.answer,
            p_status: v.status, p_note: nn(v.note), p_chunk_ids: cids,
          });
        } catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
        toast(isEdit ? 'Đã cập nhật câu mẫu' : 'Đã thêm vào bộ nhớ Boom');
        setLastReload(state.loaders.knowledge());
        return null;
      },
    });
    const initKind = entry ? entry.kind : 'advice';
    const box = $('form-body').querySelector('[data-field="chunk_ids"]');
    if (box) box.hidden = initKind !== 'guide';
  }

  function actAddChangelog() {
    openForm({
      title: 'Thêm nhật ký dạy Boom',
      desc: 'Ghi nhận mỗi lần cập nhật bản Boom production để theo dõi tiến độ cải thiện.',
      fields: [
        { name: 'version', label: 'Phiên bản / Đợt', type: 'text', placeholder: 'VD: lần 252' },
        { name: 'title', label: 'Tiêu đề thay đổi (bắt buộc)', type: 'text', maxlength: 200 },
        { name: 'detail', label: 'Chi tiết đã dạy / sửa', type: 'textarea', maxlength: 1000 },
        { name: 'checks', label: 'Kết quả kiểm tra', type: 'text', placeholder: 'VD: 48/48 PASS · QC xong' },
      ],
      okLabel: 'Lưu nhật ký',
      onSubmit: async (v) => {
        if (v.title.length < 2) return ADMIN_ERR.BAD_TITLE;
        try {
          await rpc('admin_boom_changelog_add_v1', { p_version: nn(v.version), p_title: v.title, p_detail: nn(v.detail), p_checks: nn(v.checks) });
        } catch (err) { return isAuthErr(err) ? null : adminErrText(err); }
        toast('Đã ghi nhật ký dạy Boom');
        setLastReload(state.loaders.knowledge());
        return null;
      },
    });
  }

  function renderKnowledgeModules(d, filterQ) {
    const q = String(filterQ || '').trim().toLowerCase();
    const byMod = new Map();
    for (const c of (d.chunks || [])) {
      if (q && !String(c.title || '').toLowerCase().includes(q) && !String(c.module || '').toLowerCase().includes(q) && !String(c.id || '').toLowerCase().includes(q)) continue;
      if (!byMod.has(c.module)) byMod.set(c.module, []);
      byMod.get(c.module).push(c);
    }
    const byModQ = Array.isArray(d.modules) ? new Map(d.modules.map((x) => [x.module, x])) : null;
    const sumBy = (cs, k) => cs.reduce((a, x) => a + Number(x[k] || 0), 0);
    const modStats = [...byMod.entries()].map(([m, cs]) => {
      const mq = byModQ ? (byModQ.get(m) || {}) : null;
      return { m, cs, uses: mq ? Number(mq.questions || 0) : sumBy(cs, 'uses'), ups: mq ? Number(mq.ups || 0) : sumBy(cs, 'ups'), downs: mq ? Number(mq.downs || 0) : sumBy(cs, 'downs') };
    });
    const maxUses = Math.max(1, ...modStats.map((x) => x.uses));
    const mods = clear($('kn-modules'));
    if (!modStats.length) {
      mods.append(emptyBox('Không khớp đoạn hướng dẫn nào', 'Thử từ khoá khác.'));
      return;
    }
    for (const item of modStats) {
      const ratio = Math.round((item.uses / maxUses) * 100);
      const usageSvg = svgEl('svg', { viewBox: '0 0 100 6', preserveAspectRatio: 'none', class: 'mod-bar-svg', 'aria-hidden': 'true' },
        svgEl('rect', { x: 0, y: 0, width: 100, height: 6, rx: 3, class: 'mod-bar-track' }),
        item.uses > 0 ? svgEl('rect', { x: 0, y: 0, width: Math.max(3, ratio), height: 6, rx: 3, class: 'mod-bar-fill' }) : null);
      const tbody = el('tbody', {}, ...item.cs.map((c) => el('tr', {},
        el('td', {}, el('button', { type: 'button', class: 'link', text: c.title, onclick: (ev) => openChunk(c.id, ev.currentTarget) })),
        el('td', { class: 'num', text: fmtN(c.uses) }),
        el('td', { class: 'num', text: `👍 ${fmtN(c.ups)} / 👎 ${fmtN(c.downs)}` }))));
      const tbl = el('table', { class: 'tbl' },
        el('thead', {}, el('tr', {}, el('th', { scope: 'col', text: 'Đoạn hướng dẫn' }), el('th', { scope: 'col', text: 'Số câu hỏi' }), el('th', { scope: 'col', text: 'Đánh giá' }))),
        tbody);
      mods.append(el('details', { class: 'mod-card', open: q ? true : undefined },
        el('summary', {},
          el('div', { class: 'mod-sum-top' },
            el('span', { class: 'mod-title', text: `${item.m} (${fmtN(item.cs.length)} đoạn)` }),
            el('span', { class: 'mod-stats', text: `${byModQ ? `${fmtN(item.uses)} câu hỏi` : `Dùng ${fmtN(item.uses)} lần`} · 👍 ${fmtN(item.ups)} / 👎 ${fmtN(item.downs)}` })),
          usageSvg),
        el('div', { class: 'mod-body' }, tbl)));
    }
  }

  function renderCaps() {
    const rows = [
      ['Doanh thu, số đơn, so kỳ trước (bỏ ngày 0 đơn theo thứ)', 'Chủ, quản lý, người có Báo cáo'],
      ['Món bán chạy / bán chậm, theo giờ, thứ, nhóm món (bỏ nguyên liệu)', 'Chủ, quản lý, người có Báo cáo'],
      ['So sánh chi nhánh trong chuỗi', 'Chỉ chủ chuỗi, đang mở quán trong chuỗi'],
      ['Thu Chi: thu, chi, khoản chi lớn, so kỳ trước', 'Chủ, người có Thu Chi'],
      ['Kho: sắp hết, nhập hàng, hao hụt', 'Người có Kho (nhân viên không thấy tiền)'],
      ['Chấm công / Lương: giờ làm, kỳ lương, ai đang trong ca', 'Chủ, quản lý; nhân viên chỉ thấy giờ của mình'],
      ['Khách hàng & Khuyến mãi: khách mới, ví, mã đang chạy', 'Chủ, quản lý, người có Khách hàng / Báo cáo'],
      ['Thời tiết địa phương & Tư vấn theo thời tiết', 'Chủ quán, quản lý có quyền tư vấn'],
      ['Bộ nhớ riêng của quán (hồ sơ quán, ghi nhớ chủ quán nói)', 'Chỉ áp dụng cho đúng quán đó (chủ quán bật/tắt)'],
    ];
    clear($('kn-caps')).append(
      el('table', { class: 'tbl' },
        el('thead', {}, el('tr', {}, el('th', { scope: 'col', text: 'Boom đọc được (CHỈ ĐỌC)' }), el('th', { scope: 'col', text: 'Ai được xem' }))),
        el('tbody', {}, ...rows.map(([a, b]) => el('tr', {}, el('td', { text: a }), el('td', { text: b }))))),
      el('p', { class: 'caps-note', text: 'Chưa đọc được: chi tiết từng hoá đơn, công nợ chi tiết, doanh thu theo từng nhân viên. Boom tuyệt đối không tự sửa kho hay tài chính.' }),
    );
  }

  async function loadBoomQuotas() {
    try {
      const q = await rpc('admin_boom_quotas_v1', { p_days: 30 });
      clear($('kn-quota-kpis')).append(
        bmStatCard(`$${Number(q.global_today_usd || 0).toFixed(4)}`, 'Chi phí Boom hôm nay', 'Toàn hệ thống'),
        bmStatCard(`$${Number(q.global_month_usd || 0).toFixed(4)}`, 'Chi phí tháng này', `${fmtN(q.global_month_turns)} lượt hỏi`),
        bmStatCard(fmtN(q.memory_stores || 0), 'Quán bật bộ nhớ Boom', 'boom_quan_ho_so'),
        bmStatCard(fmtN((q.stores || []).length), 'Quán phát sinh hỏi (30N)', 'Xếp theo chi phí tháng'),
      );
      const stores = q.stores || [];
      clear($('kn-quota-table')).append(stores.length
        ? el('table', { class: 'ov-table' },
          el('thead', {}, el('tr', {},
            el('th', { scope: 'col', text: 'Quán' }),
            el('th', { scope: 'col', class: 'num-col', text: 'Hôm nay' }),
            el('th', { scope: 'col', class: 'num-col', text: 'Tháng này' }),
            el('th', { scope: 'col', class: 'num-col', text: 'Chạm trần' }),
            el('th', { scope: 'col', class: 'num-col', text: '' }))),
          el('tbody', {}, ...stores.slice(0, 12).map((s) => el('tr', {},
            el('td', { 'data-label': 'Quán' }, el('b', { text: s.store_name || s.store_code || 'Quán' })),
            el('td', { 'data-label': 'Hôm nay', class: 'num-col num', text: `${fmtN(s.turns_today)} lượt · $${Number(s.cost_today_usd || 0).toFixed(4)}` }),
            el('td', { 'data-label': 'Tháng này', class: 'num-col num', text: `${fmtN(s.turns_month)} lượt · $${Number(s.cost_month_usd || 0).toFixed(4)}` }),
            el('td', { 'data-label': 'Chạm trần', class: 'num-col num' }, Number(s.budget_hits) > 0 ? el('span', { class: 'badge warn', text: `${fmtN(s.budget_hits)} lần` }) : el('span', { class: 'muted', text: '0' })),
            el('td', { class: 'ov-td-act' }, el('button', { type: 'button', class: 'btn small', text: 'Hồ sơ', onclick: (ev) => window.QNStores.openStoreDetail({ id: s.store_id, name: s.store_name }, ev.currentTarget) })),
          ))))
        : emptyBox('Chưa có chi phí Boom trong 30 ngày', ''));
    } catch (err) {
      if (isAuthErr(err)) return;
      clear($('kn-quota-kpis')).append(el('p', { class: 'muted small', text: 'Chưa tải được hạn mức chi phí (cần áp migration nâng cấp v1).' }));
      clear($('kn-quota-table'));
    }
  }

  state.loaders.knowledge = async () => {
    const errBox = $('kn-error');
    errBox.hidden = true; clear(errBox);
    loadBoomQuotas();
    try {
      const d = await rpc('admin_boom_knowledge_v1');
      knLastKnowledge = d;

      const cl = clear($('kn-changelog'));
      if (!d.changelog || !d.changelog.length) cl.append(emptyBox('Chưa có nhật ký dạy Boom', 'Mỗi đợt cập nhật kiến thức sẽ hiển thị tại đây.'));
      else {
        for (const c of d.changelog) {
          cl.append(el('div', { class: 'tl-item' },
            el('div', { class: 'tl-meta' },
              el('span', { text: fmtD(c.applied_at) }),
              c.version ? el('span', { class: 'badge code', text: c.version }) : null,
              c.checks ? el('span', { class: 'badge good', text: c.checks }) : null),
            el('div', { class: 'tl-title', text: c.title || '' }),
            c.detail ? el('div', { class: 'tl-detail', text: c.detail }) : null));
        }
      }

      const packsBox = clear($('kn-packs'));
      const p = d.packs && d.packs[0];
      if (p) {
        packsBox.append(el('div', { class: 'pack-banner' },
          el('strong', { text: `Bản đang dùng: ${p.version} · ${fmtN(p.chunk_count)} đoạn hướng dẫn` }),
          el('span', { class: 'small muted', text: `Đăng lúc ${fmtD(p.created_at)}${p.note ? ` — ${p.note}` : ''} · Tổng ${fmtN(d.packs.length)} phiên bản` })));
      } else packsBox.append(emptyBox('Chưa đăng bộ hướng dẫn nào', ''));

      renderKnowledgeModules(d, $('kn-chunk-q').value);

      const cache = clear($('kn-cache'));
      if (!d.cache || !d.cache.length) {
        cache.append(emptyBox('Bộ nhớ đang trống', 'Bấm "+ Thêm câu mẫu" để Boom trả lời tức thì không tốn token.'));
      } else {
        for (const c of d.cache) {
          cache.append(el('div', { class: 'turn-card pl-card' },
            el('div', { class: 'turn-top' },
              el('div', { class: 'turn-badges' },
                el('span', { class: 'badge info', text: CACHE_KIND_NAMES[c.kind] || 'Mẫu' }),
                el('span', { class: `badge ${c.status === 'approved' ? 'good' : ''}`, text: CACHE_STATUS_NAMES[c.status] || c.status || '' })),
              el('div', { class: 'prof-row-end' },
                el('span', { class: 'turn-meta', text: `Dùng ${fmtN(c.hits)} · 👍 ${fmtN(c.ups)} / 👎 ${fmtN(c.downs)}` }),
                el('button', { type: 'button', class: 'btn small', text: 'Sửa', onclick: () => actUpsertCache(c) }))),
            el('div', { class: 'turn-q', text: (c.questions || []).join(' | ') }),
            el('div', { class: 'turn-a', text: c.answer || '' }),
            c.note ? el('div', { class: 'small muted', text: `Ghi chú: ${c.note}` }) : null));
        }
      }
      renderCaps();
    } catch (err) {
      if (isAuthErr(err)) return;
      errBox.hidden = false;
      errBox.append(errorBox('Không tải được dữ liệu đã dạy Boom.', () => state.loaders.knowledge()));
    }
  };

  function promptBlock(title, content) {
    const textStr = String(content || '');
    return el('div', { class: 'prompt-block' },
      el('div', { class: 'prompt-head' },
        el('h4', { text: title }),
        el('button', {
          type: 'button', class: 'btn small', text: 'Sao chép',
          onclick: async () => {
            try { await navigator.clipboard.writeText(textStr); toast('Đã sao chép lời dặn'); }
            catch { toast('Trình duyệt chặn sao chép tự động'); }
          },
        })),
      el('pre', { class: 'prompt', text: textStr }));
  }

  async function loadAdminPrompt() {
    const jwt = token();
    if (!jwt) { logout('Phiên làm việc đã hết hạn, vui lòng đăng nhập lại.'); return; }
    const btn = $('kn-load-prompt');
    if (btn) { btn.disabled = true; btn.textContent = 'Đang tải lời dặn…'; }
    const gen = state.sessionGen;
    try {
      const r = await fetch(`${API}/functions/v1/boom-chat`, {
        method: 'POST',
        headers: { apikey: CFG.anonKey || '', Authorization: `Bearer ${jwt}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ mode: 'admin_prompt' }),
      });
      if (gen !== state.sessionGen) return;
      if (r.status === 401) { logout('Phiên làm việc đã hết hạn, vui lòng đăng nhập lại.'); return; }
      if (!r.ok) throw new Error(String(r.status));
      const d = await r.json();
      if (gen !== state.sessionGen) return;
      clear($('kn-prompt')).append(
        el('div', { class: 'prompt-meta' },
          el('span', { class: 'badge info', text: `Mô hình: ${d.model || '—'}` }),
          el('span', { class: `badge ${d.enabled ? 'good' : 'bad'}`, text: d.enabled ? 'Boom đang bật' : 'Boom đang tắt' }),
          el('span', { class: `badge ${d.cache_on ? 'good' : ''}`, text: d.cache_on ? 'Bộ nhớ: Bật' : 'Bộ nhớ: Tắt' }),
          el('span', { class: 'badge code', text: `Phiên bản: ${d.logic_version || '—'}` })),
        promptBlock('Lời dặn khi tư vấn kinh doanh (gồm luật + kiến thức nền)', d.advice_prompt),
        promptBlock('Lời dặn khi trả lời theo hướng dẫn ứng dụng', d.guide_prompt),
        promptBlock('Mẫu câu từ chối chủ đề ngoài phạm vi', JSON.stringify(d.refusal || {}, null, 2)),
      );
    } catch {
      if (gen !== state.sessionGen) return;
      if (btn) { btn.disabled = false; btn.textContent = 'Xem nguyên văn lời dặn'; }
      toast('Không tải được lời dặn đang chạy');
    }
  }

  function resetPromptBox() {
    clear($('kn-prompt')).append(el('button', { type: 'button', class: 'btn primary', id: 'kn-load-prompt', text: 'Xem nguyên văn lời dặn', onclick: loadAdminPrompt }));
  }

  // Nối sự kiện
  for (const c of document.querySelectorAll('#bm-filters .chip')) {
    c.addEventListener('click', () => { bm.filter = c.dataset.f; bm.offset = 0; state.loaders.boom(); });
  }
  $('bm-search').addEventListener('input', () => {
    clearTimeout(bmTimer);
    bmTimer = setTimeout(() => { bm.search = $('bm-search').value.trim(); bm.offset = 0; state.loaders.boom(); }, 350);
  });
  $('bm-range').addEventListener('change', () => { bm.offset = 0; state.loaders.boom(); });
  $('bm-refresh').addEventListener('click', () => state.loaders.boom());
  $('bm-prev').addEventListener('click', () => { bm.offset = Math.max(0, bm.offset - bm.limit); state.loaders.boom(); });
  $('bm-next').addEventListener('click', () => { bm.offset += bm.limit; state.loaders.boom(); });
  $('bm-export-csv').addEventListener('click', () => {
    if (!bm.rows.length) { toast('Không có lượt hỏi để xuất'); return; }
    downloadCsv(
      `quannho-boom-${vnToday()}.csv`,
      ['Thời gian', 'Quán', 'Người hỏi', 'Công cụ', 'Đánh giá', 'Chấm điểm', 'Cần dạy lại', 'Câu hỏi', 'Trả lời'],
      bm.rows.map((t) => [fmtD(t.created_at), t.store_name || '', t.user_name || '', toolLabel(t.tool), t.rating || '', t.verdict || '', t.needs_teaching ? 'Có' : '', t.question || '', t.answer_preview || '']),
    );
    toast(`Đã xuất ${fmtN(bm.rows.length)} lượt hỏi Boom`);
  });

  $('kn-refresh').addEventListener('click', () => state.loaders.knowledge());
  $('kn-add-cache').addEventListener('click', () => actUpsertCache(null));
  $('kn-add-changelog').addEventListener('click', () => actAddChangelog());
  $('kn-chunk-q').addEventListener('input', () => { if (knLastKnowledge) renderKnowledgeModules(knLastKnowledge, $('kn-chunk-q').value); });
  $('kn-load-prompt').addEventListener('click', loadAdminPrompt);

  state.logoutHooks.push(() => {
    bm.rows = []; bm.total = 0; bm.offset = 0; bm.store = null; knLastKnowledge = null;
    resetPromptBox();
  });

  window.QNBoom = {
    jumpToStore: (storeObj) => { bm.store = storeObj; bm.offset = 0; QN.showTab('boom'); },
  };
}());
