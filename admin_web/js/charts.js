// Biểu đồ SVG tương tác & hàm toán học trục cho /admin.
// Hỗ trợ cắt nhiều ngày đột biến (IQR/P90 cap) và ResizeObserver bọc requestAnimationFrame chống loop warning.
'use strict';

(function (global) {
  const isBrowser = typeof window !== 'undefined' && typeof document !== 'undefined';

  function niceCeiling(maxVal) {
    if (maxVal <= 4) return 4;
    const step = Math.ceil(maxVal / 4);
    if (step <= 5) return step * 4;
    const mag = Math.pow(10, Math.floor(Math.log10(step)));
    const norm = step / mag;
    const niceStep = (norm <= 1 ? 1 : norm <= 2 ? 2 : norm <= 2.5 ? 2.5 : norm <= 5 ? 5 : 10) * mag;
    return Math.ceil(niceStep * 4);
  }

  // Tính trần trục Y thông minh: xử lý được cả trường hợp có 1–3 ngày đột biến (dùng p85/median thay vì chỉ ngày thứ nhì)
  function computeChartCeiling(values, capOutlier) {
    const nums = values.map((v) => Number(v || 0)).filter((v) => Number.isFinite(v) && v >= 0);
    const maxRaw = Math.max(0, ...nums);
    if (!capOutlier || maxRaw <= 0) return { yMax: niceCeiling(maxRaw), capped: false };
    const pos = nums.filter((v) => v > 0).sort((a, b) => a - b);
    if (pos.length < 4) return { yMax: niceCeiling(maxRaw), capped: false };
    const p80 = pos[Math.min(pos.length - 1, Math.floor(pos.length * 0.8))];
    const med = pos[Math.floor(pos.length * 0.5)];
    const ref = Math.max(p80, med * 1.5);
    if (ref > 0 && maxRaw > ref * 3) {
      return { yMax: niceCeiling(ref * 1.35), capped: true };
    }
    return { yMax: niceCeiling(maxRaw), capped: false };
  }

  // Mức nhiệt (heatmap) 0..4 cho bảng giữ chân theo lứa quán
  function cohortHeatLevel(n, of) {
    if (n === null || n === undefined || !of || of <= 0) return 0;
    const pct = (Number(n) / Number(of)) * 100;
    if (pct >= 60) return 4;
    if (pct >= 35) return 3;
    if (pct >= 15) return 2;
    if (pct > 0) return 1;
    return 0;
  }

  const chartResize = isBrowser && 'ResizeObserver' in window ? new ResizeObserver((entries) => {
    window.requestAnimationFrame(() => {
      for (const e of entries) {
        const c = e.target;
        const w = Math.round(e.contentRect.width);
        if (c._chartArgs && c._chartW && w && Math.abs(Math.max(320, w) - c._chartW) > 24) {
          renderChart(c, ...c._chartArgs);
        }
      }
    });
  }) : null;

  function renderChart(container, metaBox, points, opts) {
    const QN = window.QNAdmin;
    const { svgEl, clear, fmtN, emptyBox } = QN;
    container._chartArgs = [metaBox, points, opts];
    container._chartW = 0;
    if (chartResize) chartResize.observe(container);
    clear(container);
    clear(metaBox);
    metaBox.classList.remove('active');

    if (!points || !points.length) {
      container.append(emptyBox('Chưa có dữ liệu biểu đồ', 'Số liệu sẽ hiển thị khi có quán phát sinh hoạt động.'));
      return;
    }

    const totalSum = points.reduce((acc, p) => acc + Number(p.n || 0), 0);
    const maxRaw = Math.max(0, ...points.map((p) => Number(p.n || 0)));
    const lastPt = points[points.length - 1];
    const defaultMeta = opts.summaryText(totalSum, lastPt ? lastPt.n : 0, points.length);
    metaBox.textContent = defaultMeta;

    if (maxRaw === 0) {
      container.append(opts.emptyNode ? opts.emptyNode() : emptyBox('0 trong giai đoạn này', 'Chưa ghi nhận phát sinh trong khung thời gian đã chọn.'));
      return;
    }

    const W = Math.max(320, Math.round(container.clientWidth) || 640);
    const H = opts.height || 220;
    container._chartW = W;
    const padR = 16, padT = 30, padB = 28;
    const plotH = H - padT - padB;
    const { yMax } = computeChartCeiling(points.map((p) => p.n), !!opts.capOutlier);
    const axisFmt = opts.axisFmt || fmtN;
    const padL = Math.max(38, axisFmt(yMax).length * 6.8 + 14);
    const plotW = W - padL - padR;

    const svg = svgEl('svg', { viewBox: `0 0 ${W} ${H}`, role: 'img', 'aria-label': opts.ariaLabel });

    for (let s = 0; s <= 4; s++) {
      const val = Math.round((yMax * s) / 4);
      const y = padT + plotH - (plotH * s) / 4;
      svg.append(
        svgEl('line', { x1: padL, y1: y, x2: W - padR, y2: y, class: s === 0 ? 'axis-line' : 'grid-line' }),
        svgEl('text', { x: padL - 8, y: y + 4, 'text-anchor': 'end', class: 'axis-lbl', text: axisFmt(val) }),
      );
    }

    const count = points.length;
    const xIndices = [];
    if (count <= 14) {
      const every = plotW / count < 30 ? 3 : count <= 7 ? 1 : 2;
      for (let i = 0; i < count; i += every) xIndices.push(i);
      if (xIndices[xIndices.length - 1] !== count - 1) {
        if (count - 1 - xIndices[xIndices.length - 1] < every) xIndices.pop();
        xIndices.push(count - 1);
      }
    } else {
      const steps = Math.max(2, Math.min(5, Math.floor(plotW / 85)));
      for (let k = 0; k <= steps; k++) xIndices.push(Math.round((k * (count - 1)) / steps));
    }

    const slotW = plotW / count;
    for (const idx of xIndices) {
      const cx = padL + idx * slotW + slotW / 2;
      const anchor = idx === 0 ? 'start' : idx === count - 1 ? 'end' : 'middle';
      const xPos = idx === 0 ? padL : idx === count - 1 ? W - padR : cx;
      svg.append(svgEl('text', {
        x: xPos.toFixed(1), y: H - 7, 'text-anchor': anchor, class: 'axis-lbl',
        text: opts.xAxisLabel(points[idx], idx === count - 1),
      }));
    }

    const guide = svgEl('line', { x1: 0, y1: padT, x2: 0, y2: padT + plotH, class: 'hover-guide' });
    svg.append(guide);

    const barsGroup = svgEl('g', {});
    const hitsGroup = svgEl('g', {});
    const tipGroup = svgEl('g', { hidden: '' });
    const tipRect = svgEl('rect', { rx: 6, ry: 6, height: 22, class: 'tip-bg' });
    const tipText = svgEl('text', { y: 19, 'text-anchor': 'middle', class: 'tip-txt' });
    tipGroup.append(tipRect, tipText);

    const barEls = [];
    const gap = count > 30 ? 2 : 5;
    const barW = Math.max(2.5, Math.min(34, slotW - gap));

    function activateBar(idx) {
      barEls.forEach((b, j) => b.classList.toggle('hovered', j === idx));
      const p = points[idx];
      const cx = padL + idx * slotW + slotW / 2;
      guide.setAttribute('x1', cx.toFixed(1));
      guide.setAttribute('x2', cx.toFixed(1));
      guide.classList.add('on');
      const labelStr = `${opts.tooltipLabel(p, idx === count - 1)}: ${opts.valueText ? opts.valueText(p) : `${fmtN(p.n)} quán`}`;
      metaBox.textContent = labelStr;
      metaBox.classList.add('active');
      tipText.textContent = labelStr;
      const estWidth = Math.max(96, labelStr.length * 6.8 + 18);
      const clampedX = Math.min(W - padR - estWidth / 2, Math.max(padL + estWidth / 2, cx));
      tipRect.setAttribute('x', (clampedX - estWidth / 2).toFixed(1));
      tipRect.setAttribute('y', '4');
      tipRect.setAttribute('width', estWidth.toFixed(1));
      tipText.setAttribute('x', clampedX.toFixed(1));
      tipGroup.removeAttribute('hidden');
    }

    function resetHover() {
      barEls.forEach((b) => b.classList.remove('hovered'));
      guide.classList.remove('on');
      tipGroup.setAttribute('hidden', '');
      metaBox.textContent = defaultMeta;
      metaBox.classList.remove('active');
    }

    points.forEach((p, i) => {
      const val = Number(p.n || 0);
      const isLast = i === count - 1;
      const over = val > yMax;
      const rawH = (plotH * Math.min(val, yMax)) / yMax;
      const h = val === 0 ? 2 : Math.max(3, rawH);
      const x = padL + i * slotW + (slotW - barW) / 2;
      const y = padT + plotH - h;
      const cls = `bar${val === 0 ? ' zero' : ''}${over ? ' capped' : ''}${isLast ? ` ${opts.lastCls || 'current'}` : ''}`;
      const rect = svgEl('rect', {
        x: x.toFixed(1), y: y.toFixed(1), width: barW.toFixed(1), height: h.toFixed(1),
        rx: Math.min(4, barW / 2).toFixed(1), class: cls,
      });
      barEls.push(rect);
      barsGroup.append(rect);
      if (over) {
        const lblX = Math.min(W - padR - 18, Math.max(padL + 18, x + barW / 2));
        barsGroup.append(svgEl('text', {
          x: lblX.toFixed(1), y: (padT - 7).toFixed(1), 'text-anchor': 'middle',
          class: 'axis-lbl over-lbl', text: `↑${axisFmt(val)}`,
        }));
      }

      const hit = svgEl('rect', {
        x: (padL + i * slotW).toFixed(1), y: padT, width: slotW.toFixed(1), height: plotH, class: 'hit',
      });
      hit.addEventListener('pointerenter', () => activateBar(i));
      hit.addEventListener('pointerdown', () => activateBar(i));
      hitsGroup.append(hit);
    });

    svg.addEventListener('pointerleave', resetHover);
    svg.append(barsGroup, tipGroup, hitsGroup);
    container.append(svg);
  }

  function sparkline(values, label) {
    const { svgEl } = window.QNAdmin;
    const vals = values.map((v) => Number(v || 0));
    if (vals.length < 2) return null;
    const W = 120, H = 32;
    const { yMax } = computeChartCeiling(vals, true);
    const max = Math.max(1, yMax);
    const step = vals.length > 1 ? W / (vals.length - 1) : W;
    const pts = vals.map((v, i) => `${(i * step).toFixed(1)},${(H - 2 - (Math.min(v, max) / max) * (H - 4)).toFixed(1)}`);
    return svgEl('svg', { viewBox: `0 0 ${W} ${H}`, preserveAspectRatio: 'none', class: 'ov-spark', role: 'img', 'aria-label': label },
      svgEl('path', { d: `M0,${H} L${pts.join(' L')} L${W},${H} Z`, class: 'ov-spark-area' }),
      svgEl('polyline', { points: pts.join(' '), class: 'ov-spark-line', 'vector-effect': 'non-scaling-stroke' }),
    );
  }

  function hBar(ratio, cls) {
    const { svgEl } = window.QNAdmin;
    const w = Math.round(Math.max(0, Math.min(1, ratio)) * 1000);
    return svgEl('svg', { viewBox: '0 0 1000 6', preserveAspectRatio: 'none', class: 'ov-hbar', 'aria-hidden': 'true' },
      svgEl('rect', { x: 0, y: 0, width: 1000, height: 6, rx: 3, class: 'ov-hbar-track' }),
      w > 0 ? svgEl('rect', { x: 0, y: 0, width: Math.max(12, w), height: 6, rx: 3, class: cls || 'ov-hbar-fill' }) : null,
    );
  }

  const exported = { niceCeiling, computeChartCeiling, cohortHeatLevel, renderChart, sparkline, hBar };
  if (isBrowser) window.QNCharts = exported;
  if (typeof module !== 'undefined' && module.exports) module.exports = exported;
}(typeof window !== 'undefined' ? window : globalThis));
