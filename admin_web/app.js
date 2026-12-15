// Điểm khởi chạy trang quản trị nền tảng Quán Nhỏ (/admin).
// Toàn bộ nghiệp vụ đã tách thành các module độc lập trong admin_web/js/*.js (CSP script-src 'self').
'use strict';

(function () {
  const QN = window.QNAdmin;
  const TAB_ORDER = ['overview', 'stores', 'plans', 'support', 'boom', 'knowledge', 'system'];

  QN.bindCoreEvents();

  for (const b of document.querySelectorAll('.tab[data-tab]')) {
    b.addEventListener('click', () => QN.showTab(b.dataset.tab));
    b.addEventListener('keydown', (e) => {
      const idx = TAB_ORDER.indexOf(b.dataset.tab);
      if (idx < 0) return;
      let nextIdx = -1;
      if (e.key === 'ArrowRight' || e.key === 'ArrowDown') nextIdx = (idx + 1) % TAB_ORDER.length;
      else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') nextIdx = (idx - 1 + TAB_ORDER.length) % TAB_ORDER.length;
      if (nextIdx >= 0) {
        e.preventDefault();
        const targetTab = TAB_ORDER[nextIdx];
        QN.showTab(targetTab);
        const nextBtn = QN.$(`tabbtn-${targetTab}`);
        if (nextBtn) nextBtn.focus();
      }
    });
  }

  QN.start();
}());
