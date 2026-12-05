// Hàm máy chủ boom-chat — Boom trả lời câu hỏi "cách làm" bằng GPT (mặc định gpt-4o-mini) DỰA TRÊN đoạn hướng dẫn.
// ke-hoach-trien-khai-boom.md Bước 4.2. Khoá OpenAI chỉ đọc từ biến môi trường của dịch vụ hàm trên VPS —
// không bao giờ trả về app, không ghi vào sổ / nhật ký. App chỉ gửi MÃ đoạn hướng dẫn; nội dung lấy từ bản
// hướng dẫn đã đăng trên máy chủ (boom_help_packs) → không dùng hàm này làm cổng GPT tuỳ ý được.
// Chế độ 'advice' (24/10): tư vấn kinh doanh cho quán khi không có đoạn hướng dẫn liên quan.
// Luật của Boom (logic.ts): ở chế độ tư vấn / ghi sổ, câu chắc chắn ngoài phạm vi (chính trị, tôn giáo, lập trình,
// số liệu quán khác…) bị chặn TRƯỚC khi gọi GPT — trả câu từ chối, ghi sổ 'blocked', không tốn tiền. Chế độ trả lời
// theo hướng dẫn KHÔNG qua bộ lọc (đã gắn đoạn hướng dẫn cụ thể; bộ lọc chặn nhầm sẽ che mất bài đã duyệt).
// Bộ nhớ câu đã duyệt (Bước 4.3): câu hỏi giống câu đã duyệt → trả câu đó, KHÔNG gọi GPT (chạy cả khi chưa có
// khoá; tắt riêng bằng BOOM_CACHE_ENABLED=false). Câu loại hướng dẫn chỉ dùng khi bài hướng dẫn chưa đổi.
// Lớp hai: câu dặn GPT có luật; câu trả lời chép mã / GPT tự từ chối → trả câu từ chối chuẩn (blocked: 'model').
//
// Biến môi trường:
//   OPENAI_API_KEY (thiếu → AI_DISABLED, app trả nguyên văn)   BOOM_AI_ENABLED (mặc định false)
//   BOOM_OPENAI_MODEL (gpt-4o-mini)          BOOM_USER_PER_HOUR (30)        BOOM_UNANSWERED_PER_HOUR (60)
//   BOOM_STORE_USD_PER_DAY (0.5)             BOOM_STORE_USD_PER_MONTH (3)   BOOM_MONTH_USD_CAP (10, cả hệ thống)
//   BOOM_PRICE_IN_PER_M / BOOM_PRICE_OUT_PER_M (0.15 / 0.6)   BOOM_CACHE_ENABLED (mặc định true)
//   BOOM_OPENAI_BASE_URL + BOOM_ALLOW_TEST_BASE=true — CHỈ khi test (không thì luôn là api.openai.com)
//   JWT_SECRET, SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (có sẵn trong dịch vụ hàm của Supabase tự host)
import * as jose from 'jsr:@panva/jose@6';
import { laySoChoCau } from './hoi.ts';
import { chonBai, soTayChoBoom } from './so_tay.ts';
import { docBanHang, docDoanhThuNgay } from './ban_hang.ts';
import { giaTriChiSo, ketQuaChoBoom, kyDo, type LoiKhuyenDaLuu, ngayVN, rutLoiKhuyen, traLoiCoLam } from './loi_khuyen.ts';
import { canDon, docDon, keHoachDon, loiDanDon, toiLuotDon } from './don_dem.ts';
import { boNhoChoBoom, coTheRut, docRutGhiNho, dongGhiNho, dsChoRut, type GhiNho, keHoachGhi2, type KeHoachGhi, laHoiNho, lenhBoNho, loiDanRutGhiNho } from './bo_nho_quan.ts';
import { cauHinh as cauHinhThoiTiet, ghiNguonThoiTiet, HOI_MUA_BAN, HOI_THOI_TIET, HOI_THOI_TIET_RO, layMuaDaQua, layNguon, layThoiTiet, parseViTri, thoiTietChoBoom, type ViTri } from './thoi_tiet.ts';
import { canGiuKy, cauGiuKy } from './ky.ts';
import {
  ghiApTay,
  gonKhiKhongDon,
  muaLonVaDoanhThu,
  thoiTietVoiSoQuan,
  ghiKy,
  boCauTiengAnh,
  tranMoiGio,
  ADVICE_PROMPT,
  SYSTEM_PROMPT,
  blockReason,
  CHAIN_LOG_NOTE,
  MODULE_LOG_NOTE,
  buildMessages,
  cacheKey,
  type CachedAnswer,
  chunkHash,
  clipAnswer,
  costUsd,
  findCached,
  goiNguoiHoi,
  DANH_XUNG,
  type HelpChunk,
  type Persona,
  chiHoiCachDung,
  modelRefused,
  noiTiepHuongDan,
  isUuid,
  LIMITS,
  openaiBase,
  packToMap,
  parseRequest,
  pickChunks,
  plainAnswer,
  REFUSAL,
  RETRY_SCOPE_NOTE,
  looksBusiness,
  loaiCau,
  isScopeRefusal,
  guessesAppFeature,
  memorySince,
  chonViecCu,
  locViecCu,
  VIEC_CU_NGAY,
  type MemoryTurn,
  type ViecCu,
  pickMemory,
  redact,
  refusalFor,
  kiemTraLoi,
  noteKiem,
  soLieuGoc,
} from './logic.ts';
import { parseFacts, type ShopFacts } from './logic.ts';

const env = (k: string, d = '') => Deno.env.get(k) ?? d;
const num = (k: string, d: number) => {
  const v = Number(env(k));
  return Number.isFinite(v) && v > 0 ? v : d;
};

const OPENAI_KEY = env('OPENAI_API_KEY');
const MODEL = env('BOOM_OPENAI_MODEL', 'gpt-4o-mini');
const ENABLED = env('BOOM_AI_ENABLED', 'false') === 'true';
const CACHE_ON = env('BOOM_CACHE_ENABLED', 'true') !== 'false';
const OPENAI_BASE = openaiBase(env('BOOM_OPENAI_BASE_URL'), env('BOOM_ALLOW_TEST_BASE') === 'true');
const QUOTA = {
  p_user_per_hour: num('BOOM_USER_PER_HOUR', 30),
  p_unanswered_per_hour: num('BOOM_UNANSWERED_PER_HOUR', 60),
  p_store_usd_day: num('BOOM_STORE_USD_PER_DAY', 0.5),
  p_store_usd_month: num('BOOM_STORE_USD_PER_MONTH', 3),
  p_global_usd_month: num('BOOM_MONTH_USD_CAP', 10),
};
// 02/12: quán Demo (thử Boom) được hỏi 80 câu / giờ; quán khác giữ BOOM_USER_PER_HOUR
const QUAN_THU = {
  ids: env('BOOM_TEST_STORE_IDS', '00000000-0000-0000-0000-000000009999').split(',').map((x) => x.trim()).filter(Boolean),
  tran: num('BOOM_TEST_STORE_PER_HOUR', 80),
};
// mô hình đời mới (gpt-5.x, gpt-6.x…): không nhận max_tokens / temperature, có mức suy nghĩ (03/11: gpt-6-luna + 'none'
// chấm kín +3,3 / 16 so gpt-4o-mini, rẻ hơn, ~3,4 giây — .docs/lo-trinh-boom-co-van.md)
const DOI_MOI = !/^gpt-(?:3|4)/.test(MODEL);
const REASONING = env('BOOM_REASONING', 'none');
// lần 214 (09/11; 211 'low' cho mọi câu bị lỗi quá giờ 16 giây → hoàn tác): câu tư vấn gọi SONG SONG none + low; low xong trong
// BOOM_LOW_CHO_MS (mặc định 9000) thì dùng low (chấm mù +0,65 ± 0,45 so none), không thì dùng none như cũ. 72 câu gọi thẳng: low ≤ 9 giây 55 / 72.
const LOW_CHO_MS = Number(env('BOOM_LOW_CHO_MS', '9000')) || 0;
const PRICES = {
  inPerM: num('BOOM_PRICE_IN_PER_M', MODEL === 'gpt-6-luna' ? 0.1 : 0.15),
  outPerM: num('BOOM_PRICE_OUT_PER_M', MODEL === 'gpt-6-luna' ? 0.5 : 0.6),
};
// 15/11: câu tư vấn (mode advice) dùng mô hình riêng BOOM_MODEL_TU_VAN; không đặt thì như cũ. gpt-6-sol chấm mù 180 cặp kín
// +0,76 ± 0,26 / 16 so luna, nhanh hơn, đắt gấp ~17 (.docs/ke-hoach-boom-phan-tang-mo-hinh.md mục 4d). Giá riêng để trần tiền quán tính đúng.
const MODEL_TV = env('BOOM_MODEL_TU_VAN', MODEL);
const PRICES_TV = MODEL_TV === MODEL ? PRICES : { inPerM: num('BOOM_PRICE_TV_IN_PER_M', 2), outPerM: num('BOOM_PRICE_TV_OUT_PER_M', 10) };
const UPSTREAM_TIMEOUT_MS = 12_000; // app chờ 20 giây — máy chủ bỏ trước để không trả tiền cho câu không ai thấy
const SB_URL = env('SUPABASE_URL', 'http://kong:8000');
const SERVICE_KEY = env('SUPABASE_SERVICE_ROLE_KEY');
const ANON_KEY = env('SUPABASE_ANON_KEY');
const JWT_SECRET = env('JWT_SECRET');

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(status: number, body: unknown) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
}

const svcHeaders = () => ({
  apikey: SERVICE_KEY,
  Authorization: `Bearer ${SERVICE_KEY}`,
  'Content-Type': 'application/json',
});

/** Vé quản trị (token_use = 'admin', cổng /api/auth/admin-jwt cấp) → id người dùng; null nếu không phải. */
async function adminCaller(req: Request): Promise<string | null> {
  const h = req.headers.get('authorization') ?? '';
  const token = h.startsWith('Bearer ') ? h.slice(7).trim() : '';
  if (!token || !JWT_SECRET) return null;
  try {
    const { payload } = await jose.jwtVerify(token, new TextEncoder().encode(JWT_SECRET), {
      algorithms: ['HS256'],
      requiredClaims: ['exp', 'sub'],
    });
    if (payload.role !== 'qn_admin' || payload.token_use !== 'admin' || !isUuid(payload.sub)) return null;
    const ok = await rest('rpc/admin_is_platform_admin_v1', { method: 'POST', body: JSON.stringify({ p_user: payload.sub }) });
    return ok === true ? (payload.sub as string) : null;
  } catch {
    return null;
  }
}

/** Lịch sử NGUYÊN VĂN cho trang quản trị (bảng khoá, chỉ hàm admin_* đọc). Lỗi ghi không ảnh hưởng câu trả lời. */
async function writeFull(row: {
  log_id?: string | null; store_id: string; user_id: string; source: 'gpt' | 'app'; tool: string | null;
  question: string; answer: string | null; chunk_ids?: string[];
}): Promise<boolean> {
  try {
    const res = await rest('rpc/boom_qa_full_write_v1', {
      method: 'POST',
      body: JSON.stringify({
        p_log_id: row.log_id ?? null, p_store: row.store_id, p_user: row.user_id, p_source: row.source,
        p_tool: row.tool, p_question: redact(row.question), p_answer: row.answer === null ? null : redact(row.answer),
        p_chunk_ids: row.chunk_ids ?? [],
      }),
      signal: AbortSignal.timeout(2000),
    }) as { ok?: boolean };
    return res?.ok === true;
  } catch {
    return false; // bảng chưa có / chậm → bỏ qua
  }
}

/** Người gọi: JWT HS256 của app (role authenticated, có hạn) → id người dùng; null nếu không hợp lệ. */
async function callerId(req: Request): Promise<string | null> {
  const h = req.headers.get('authorization') ?? '';
  const token = h.startsWith('Bearer ') ? h.slice(7).trim() : '';
  if (!token || !JWT_SECRET) return null;
  try {
    const { payload } = await jose.jwtVerify(token, new TextEncoder().encode(JWT_SECRET), {
      algorithms: ['HS256'],
      requiredClaims: ['exp', 'sub'],
    });
    return payload.role === 'authenticated' && isUuid(payload.sub) ? (payload.sub as string) : null;
  } catch {
    return null;
  }
}

async function rest(path: string, init?: RequestInit) {
  const r = await fetch(`${SB_URL}/rest/v1/${path}`, { ...init, headers: svcHeaders() });
  if (!r.ok) throw new Error(`REST_${r.status}`);
  return await r.json();
}

const THOI_TIET = cauHinhThoiTiet((k) => Deno.env.get(k));

// Bộ nhớ riêng từng quán (07/11, NHÁP): mặc định TẮT; bật bằng BOOM_BO_NHO=1 sau khi Chủ Quán duyệt và đã áp migration
// 20261107_boom_bo_nho_quan_v1. BOOM_BO_NHO_BO_QUA: mã quán không dùng bộ nhớ (quán Demo nhiều người dùng chung).
const BO_NHO = Deno.env.get('BOOM_BO_NHO') === '1';
// Sổ tay tiếp thị (08/11, chỉ câu tiếp thị; đo chấm mù trước khi bật): mặc định TẮT, bật bằng BOOM_SO_TAY=1
const SO_TAY = Deno.env.get('BOOM_SO_TAY') === '1';
const ASK_TAT_APP = Deno.env.get('BOOM_ASK_TAT_APP') === '1';
const BO_NHO_BO_QUA = new Set((Deno.env.get('BOOM_BO_NHO_BO_QUA') ?? '').split(',').map((x) => x.trim()).filter(Boolean));

/** Ghi nhớ còn hiệu lực của quán; null = không dùng bộ nhớ (tắt, quán bỏ qua, chủ quán tắt, lỗi đọc). */
async function docBoNho(storeId: string): Promise<GhiNho[] | null> {
  if (!BO_NHO || BO_NHO_BO_QUA.has(storeId)) return null;
  try {
    const sig = AbortSignal.timeout(1200);
    const [hs, ds] = await Promise.all([
      rest(`boom_quan_ho_so?select=tat&store_id=eq.${storeId}&limit=1`, { signal: sig }),
      rest(`boom_quan_ghi_nho?select=id,noi_dung,loai,nguon,trang_thai,muc_xem,hang_muc,thay_cho&store_id=eq.${storeId}&trang_thai=neq.het_hieu_luc&order=cap_nhat.desc&limit=200`, { signal: sig }),
    ]);
    if (Array.isArray(hs) && hs[0]?.tat === true) return null;
    return Array.isArray(ds) ? ds as GhiNho[] : [];
  } catch {
    return null;
  }
}

/** Chủ quán: chủ trên bảng stores hoặc thành viên is_owner (như hàm _boom_la_chu). */
async function laChuQuan(storeId: string, userId: string): Promise<boolean> {
  const [o, m] = await Promise.all([
    rest(`stores?select=id&id=eq.${storeId}&owner_user_id=eq.${userId}&limit=1`).catch(() => []),
    rest(`store_members?select=user_id&store_id=eq.${storeId}&user_id=eq.${userId}&is_owner=is.true&limit=1`).catch(() => []),
  ]);
  return (Array.isArray(o) && o.length > 0) || (Array.isArray(m) && m.length > 0);
}

/**
 * Rút điều lâu dài về quán từ câu hỏi và lập kế hoạch ghi (chưa ghi). Lần 245: chạy song song với lúc trả lời để báo ngay
 * trong câu trả lời; chỉ ghi (apBoNho) khi câu trả lời đã xong. Lỗi → null, không ảnh hưởng câu trả lời.
 */
async function rutBoNho(laChu: boolean, question: string, cu: GhiNho[]): Promise<KeHoachGhi | null> {
  if (!coTheRut(question)) return null;
  try {
    const res = await fetch(`${OPENAI_BASE}/chat/completions`, {
      method: 'POST',
      signal: AbortSignal.timeout(15_000),
      headers: { Authorization: `Bearer ${OPENAI_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model: MODEL,
        ...(DOI_MOI ? { max_completion_tokens: 600, reasoning_effort: REASONING } : { temperature: 0, max_tokens: 500 }),
        // lần 243: đưa kèm điều đã nhớ để mô hình chọn thêm / sửa / hết hiệu lực / bỏ qua (kiểu Mem0)
        messages: [{ role: 'user', content: loiDanRutGhiNho(question, dsChoRut(cu, laChu), laChu) }],
      }),
    });
    if (!res.ok) return (await res.body?.cancel(), null);
    const d = await res.json();
    return keHoachGhi2(docRutGhiNho(String(d?.choices?.[0]?.message?.content ?? '')), cu, laChu);
  } catch {
    return null;
  }
}

async function apBoNho(storeId: string, userId: string, kq: KeHoachGhi | null): Promise<void> {
  if (!kq) return;
  try {
    const ghi = (path: string, method: string, body: unknown) =>
      fetch(`${SB_URL}/rest/v1/${path}`, { method, headers: { ...svcHeaders(), Prefer: 'return=minimal' }, body: JSON.stringify(body), signal: AbortSignal.timeout(3000) })
        .then((x) => x.body?.cancel());
    const homNay = new Date(Date.now() + 7 * 3600_000).toISOString().slice(0, 10);
    if (kq.het_hieu_luc.length) await ghi(`boom_quan_ghi_nho?id=in.(${kq.het_hieu_luc.join(',')})`, 'PATCH', { trang_thai: 'het_hieu_luc', den_ngay: homNay });
    const moi = [...kq.them, ...(kq.can_hoi ? [kq.can_hoi] : [])].map((g) => ({ ...g, store_id: storeId, nguoi_noi: userId }));
    if (moi.length) await ghi('boom_quan_ghi_nho', 'POST', moi);
  } catch {
    // ghi nhớ là phần thêm; lỗi không được làm hỏng gì
  }
}

/**
 * Lần 248 (giai đoạn 5): dọn bộ nhớ quán, mỗi quán tối đa một lần / 20 giờ, chạy nền sau câu trả lời (không cron).
 * Ghi mốc trước khi dọn để hai câu cùng lúc không dọn hai lần. Lỗi thì bỏ, lần sau dọn.
 */
async function donBoNho(storeId: string): Promise<void> {
  try {
    const sig = () => AbortSignal.timeout(3000);
    const hs = await rest(`boom_quan_ho_so?select=don_luc&store_id=eq.${storeId}&limit=1`, { signal: sig() });
    if (!toiLuotDon(Array.isArray(hs) ? hs[0]?.don_luc : null)) return;
    const ghi = (path: string, method: string, body: unknown, prefer = 'return=minimal') =>
      fetch(`${SB_URL}/rest/v1/${path}`, { method, headers: { ...svcHeaders(), Prefer: prefer }, body: JSON.stringify(body), signal: sig() })
        .then((x) => { void x.body?.cancel(); if (!x.ok) throw new Error(`REST_${x.status}`); });
    await ghi('boom_quan_ho_so?on_conflict=store_id', 'POST', { store_id: storeId, don_luc: new Date().toISOString() }, 'resolution=merge-duplicates,return=minimal');
    const ds = await rest(`boom_quan_ghi_nho?select=id,noi_dung,loai,nguon,trang_thai,muc_xem,hang_muc,chi_tiet,tu_ngay&store_id=eq.${storeId}&trang_thai=neq.het_hieu_luc&order=tao_luc.asc&limit=60`, { signal: sig() });
    if (!Array.isArray(ds) || !canDon(ds)) return;
    const res = await fetch(`${OPENAI_BASE}/chat/completions`, {
      method: 'POST',
      signal: AbortSignal.timeout(30_000),
      headers: { Authorization: `Bearer ${OPENAI_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model: MODEL,
        ...(DOI_MOI ? { max_completion_tokens: 900, reasoning_effort: REASONING } : { temperature: 0, max_tokens: 700 }),
        messages: [{ role: 'user', content: loiDanDon(ds, ngayVN(Date.now())) }],
      }),
    });
    if (!res.ok) return void (await res.body?.cancel());
    const kq = keHoachDon(docDon(String((await res.json())?.choices?.[0]?.message?.content ?? '')), ds, ngayVN(Date.now()));
    // thêm câu gộp trước, rồi mới cho điều cũ hết hiệu lực: lỗi giữa chừng thì chỉ thừa, không mất
    if (kq.them.length) await ghi('boom_quan_ghi_nho', 'POST', kq.them.map((g) => ({ ...g, store_id: storeId })));
    if (kq.het.length) await ghi(`boom_quan_ghi_nho?id=in.(${kq.het.join(',')})`, 'PATCH', { trang_thai: 'het_hieu_luc', den_ngay: ngayVN(Date.now()) });
  } catch {
    // dọn là phần thêm; lỗi không được làm hỏng gì
  }
}

/**
 * Lời khuyên tới ngày đo: đọc số đúng khoảng thử bằng vé của người hỏi (RLS), ghi kết quả, trả khối báo cho Boom.
 * Người hỏi không xem được số bán hàng → không đo, để lần sau chủ quán hỏi. Tối đa 2 việc, quá 3 giây thì bỏ.
 */
async function doLoiKhuyen(storeId: string, userId: string, jwt: string): Promise<string> {
  try {
    const den = await rest(`boom_quan_loi_khuyen?select=id,noi_dung,chi_so,moc_dau,ngay_bat_dau,ngay_do,ket_qua,chu_quan_lam&store_id=eq.${storeId}&ket_qua=is.null&ngay_do=lte.${ngayVN(Date.now())}&order=ngay_do.asc&limit=2`, { signal: AbortSignal.timeout(1000) });
    if (!Array.isArray(den) || !den.length) return '';
    const xong: { l: LoiKhuyenDaLuu; sau: number }[] = [];
    await Promise.race([
      Promise.all((den as LoiKhuyenDaLuu[]).map(async (l) => {
        const raw = await docBanHang({ sbUrl: SB_URL, anonKey: ANON_KEY, jwt, storeId, userId }, kyDo(l));
        const sau = raw ? giaTriChiSo(l.chi_so, parseFacts(raw)) : null;
        if (sau === null) return;
        await fetch(`${SB_URL}/rest/v1/boom_quan_loi_khuyen?id=eq.${l.id}`, { method: 'PATCH', headers: { ...svcHeaders(), Prefer: 'return=minimal' }, body: JSON.stringify({ ket_qua: Math.round(sau * 100) / 100 }) })
          .then((x) => x.body?.cancel());
        xong.push({ l, sau });
      })),
      new Promise((ok) => setTimeout(ok, 3000)),
    ]);
    return ketQuaChoBoom(xong);
  } catch {
    return '';
  }
}

/** Sau khi trả lời: ghi việc đo được (tối đa 2), bỏ việc trùng chỉ số đang chờ đo. */
async function ghiLoiKhuyen(storeId: string, answer: string, facts: ShopFacts | null | undefined): Promise<void> {
  try {
    const moi = rutLoiKhuyen(answer, facts, Date.now());
    if (!moi.length) return;
    const dang = await rest(`boom_quan_loi_khuyen?select=chi_so&store_id=eq.${storeId}&ket_qua=is.null`, { signal: AbortSignal.timeout(1500) });
    const co = new Set(Array.isArray(dang) ? dang.map((x: { chi_so: string }) => x.chi_so) : []);
    const ghi = moi.filter((x) => !co.has(x.chi_so)).map((x) => ({ ...x, store_id: storeId }));
    if (ghi.length) {
      await fetch(`${SB_URL}/rest/v1/boom_quan_loi_khuyen`, { method: 'POST', headers: { ...svcHeaders(), Prefer: 'return=minimal' }, body: JSON.stringify(ghi), signal: AbortSignal.timeout(3000) })
        .then((x) => x.body?.cancel());
    }
  } catch {
    // phần thêm, lỗi thì bỏ
  }
}

/**
 * 09/11: chủ quán trả lời "có / chưa làm" ngay sau lượt Boom báo kết quả (sổ ghi '+do_ket_qua', trong 30 phút)
 * → ghi chu_quan_lam cho việc vừa đo (đo trong 3 ngày qua, còn 'chua_biet'). Không chắc là trả lời thì không ghi.
 */
async function ghiCoLam(storeId: string, userId: string, coLam: 'co' | 'khong', logId: string): Promise<void> {
  try {
    // bỏ chính lượt này (đã ghi xong trước khi chạy nền)
    const truoc = await rest(`boom_qa_log?select=model,created_at&user_id=eq.${userId}&store_id=eq.${storeId}&status=eq.ok&id=neq.${logId}&order=created_at.desc&limit=1`, { signal: AbortSignal.timeout(1000) });
    const t = Array.isArray(truoc) ? truoc[0] : null;
    if (!t || !String(t.model ?? '').includes('do_ket_qua') || Date.now() - Date.parse(t.created_at) > 30 * 60_000) return;
    const tu = ngayVN(Date.now() - 3 * 86_400_000);
    await fetch(`${SB_URL}/rest/v1/boom_quan_loi_khuyen?store_id=eq.${storeId}&ket_qua=not.is.null&chu_quan_lam=eq.chua_biet&ngay_do=gte.${tu}`, {
      method: 'PATCH', headers: { ...svcHeaders(), Prefer: 'return=minimal' }, body: JSON.stringify({ chu_quan_lam: coLam }), signal: AbortSignal.timeout(3000),
    }).then((x) => x.body?.cancel());
  } catch {
    // phần thêm, lỗi thì bỏ
  }
}

/** Việc chạy sau khi đã trả lời (máy chủ Supabase giữ tiến trình tới khi xong). */
function chayNen(p: Promise<void>) {
  const er = (globalThis as { EdgeRuntime?: { waitUntil?: (p: Promise<unknown>) => void } }).EdgeRuntime;
  if (er?.waitUntil) er.waitUntil(p);
  else p.catch(() => {});
}

/** Khu vực quán chủ quán đã chọn (app_settings 'thoi_tiet_vi_tri'); chưa chọn hoặc lỗi → null. */
async function viTriQuan(storeId: string): Promise<ViTri | null> {
  if (!THOI_TIET) return null;
  const rows = await rest(`app_settings?select=value&store_id=eq.${storeId}&key=eq.thoi_tiet_vi_tri&limit=1`, { signal: AbortSignal.timeout(1000) }).catch(() => null);
  return Array.isArray(rows) && rows[0] ? parseViTri(rows[0].value) : null;
}

async function isMember(storeId: string, userId: string): Promise<boolean> {
  const [m, o] = await Promise.all([
    rest(`store_members?select=user_id&store_id=eq.${storeId}&user_id=eq.${userId}&limit=1`),
    rest(`stores?select=id&id=eq.${storeId}&owner_user_id=eq.${userId}&limit=1`),
  ]);
  return (Array.isArray(m) && m.length > 0) || (Array.isArray(o) && o.length > 0);
}

/** Trí nhớ 5 giờ: tối đa 4 lượt GPT trả lời gần nhất của người hỏi ở quán này (lỗi → không nhớ). */
/** Các câu người này hỏi trong 10 phút qua, mới nhất trước (không tính trước lúc bấm làm mới chat); chậm / lỗi → rỗng, về kỳ mặc định. */
async function cauVuaHoi(storeId: string, userId: string, memoryAgeS: number | null | undefined): Promise<string[]> {
  try {
    const moc = Math.max(Date.now() - 600_000, memorySince(new Date(), memoryAgeS).getTime());
    const rows = await rest(
      `boom_qa_log?select=question&user_id=eq.${userId}&store_id=eq.${storeId}&status=eq.ok&created_at=gte.${encodeURIComponent(new Date(moc).toISOString())}&order=created_at.desc&limit=5`,
      { signal: AbortSignal.timeout(1000) },
    );
    return Array.isArray(rows) ? rows.map((x) => x?.question).filter((q): q is string => typeof q === 'string') : [];
  } catch {
    return [];
  }
}

/** Lần 263: mã các bài hướng dẫn của lượt ngay trước (≤ 10 phút), cho câu nối tiếp ngắn dùng lại. Lỗi đọc → coi như không có. */
async function doanVuaDung(storeId: string, userId: string): Promise<string[]> {
  try {
    const rows = await rest(
      `boom_qa_log?select=chunk_ids&user_id=eq.${userId}&store_id=eq.${storeId}&status=eq.ok&created_at=gte.${encodeURIComponent(new Date(Date.now() - 600_000).toISOString())}&order=created_at.desc&limit=1`,
      { signal: AbortSignal.timeout(1000) },
    );
    const ids = Array.isArray(rows) ? rows[0]?.chunk_ids : null;
    return Array.isArray(ids) ? ids.filter((x): x is string => typeof x === 'string').slice(0, 8) : [];
  } catch {
    return [];
  }
}

async function recall(storeId: string, userId: string, since: Date): Promise<{ turns: MemoryTurn[]; hasData: boolean }> {
  try {
    const rows = await rest(
      `boom_qa_log?select=question,answer,rating,model&user_id=eq.${userId}&store_id=eq.${storeId}&status=eq.ok` +
        `&answer=not.is.null&created_at=gte.${encodeURIComponent(since.toISOString())}&order=created_at.desc&limit=8`,
      { signal: AbortSignal.timeout(1500) }, // sổ chậm → bỏ trí nhớ, không làm treo câu trả lời
    );
    if (!Array.isArray(rows)) return { turns: [], hasData: false };
    // Trí nhớ có câu trả lời kèm số liệu riêng của quán → lượt này cũng gắn nhãn số liệu (ẩn khỏi hàng chờ duyệt)
    return { turns: pickMemory(rows), hasData: rows.some((x) => String(x?.model ?? '').includes('so_lieu')) };
  } catch {
    return { turns: [], hasData: false };
  }
}

/**
 * Việc đã gợi ý 30 ngày qua (câu tư vấn có số liệu, cũ hơn trí nhớ ngắn) — sổ chậm / lỗi → bỏ qua.
 * Lần 242: chủ quán thấy cả việc đã gợi ý cho nhân viên; nhân viên chỉ thấy việc của mình (câu trả lời cho chủ có số nhân viên không được xem).
 */
async function viecDaGoiY(storeId: string, userId: string, before: Date, laChu: boolean): Promise<ViecCu[]> {
  try {
    const from = new Date(Date.now() - VIEC_CU_NGAY * 86400_000);
    const rows = await rest(
      `boom_qa_log?select=question,answer,rating,created_at,user_id${laChu ? '' : `&user_id=eq.${userId}`}&store_id=eq.${storeId}&status=eq.ok&model=like.*so_lieu*` +
        `&answer=not.is.null&created_at=gte.${encodeURIComponent(from.toISOString())}&created_at=lt.${encodeURIComponent(before.toISOString())}` +
        `&order=created_at.desc&limit=20`,
      { signal: AbortSignal.timeout(1500) },
    );
    return Array.isArray(rows) ? chonViecCu(rows, userId) : [];
  } catch {
    return [];
  }
}

/** Tên + cách gọi (Anh / Chị) người hỏi tự chọn — lỗi / chưa có thì Boom gọi "Anh/Chị". */
async function persona(userId: string): Promise<Persona | null> {
  try {
    const rows = await rest(`user_accounts?select=display_name,boom_xung_ho&id=eq.${userId}&limit=1`);
    const r = Array.isArray(rows) ? rows[0] : null;
    if (!r) return null;
    const x = typeof r.boom_xung_ho === 'string' && Object.hasOwn(DANH_XUNG, r.boom_xung_ho) ? r.boom_xung_ho : null;
    return { xung_ho: x, ten: typeof r.display_name === 'string' ? r.display_name : null };
  } catch {
    return null;
  }
}

// Bản hướng dẫn đã đăng. Mỗi phiên bản không bao giờ sửa → giữ trong bộ nhớ theo phiên bản.
// App gửi phiên bản nó đang dùng; máy chủ chưa có bản đó (app mới hơn) → dùng bản mới nhất.
const packByVersion = new Map<number, Map<string, HelpChunk>>();
async function helpPack(version: number | null): Promise<Map<string, HelpChunk>> {
  if (version !== null && packByVersion.has(version)) return packByVersion.get(version)!;
  let rows = version !== null ? await rest(`boom_help_packs?select=version,content&version=eq.${version}`) : [];
  if (!Array.isArray(rows) || rows.length === 0) {
    rows = await rest('boom_help_packs?select=version,content&order=version.desc&limit=1');
  }
  const row = Array.isArray(rows) ? rows[0] : null;
  const map = packToMap(row ? row.content : null);
  if (row && typeof row.version === 'number' && packByVersion.size < 20) packByVersion.set(row.version, map);
  return map;
}

// Bộ nhớ câu đã duyệt — nạp lại sau 5 phút (duyệt thêm / gỡ câu có tác dụng trong ≤ 5 phút); khoá so khớp tính
// sẵn một lần khi nạp. Nạp lỗi (chưa có bảng…) → coi như trống trong 1 phút, không gọi lại mỗi câu.
let cacheList: { at: number; ttl: number; list: CachedAnswer[] } | null = null;
async function cachedAnswers(): Promise<CachedAnswer[]> {
  if (cacheList && Date.now() - cacheList.at < cacheList.ttl) return cacheList.list;
  try {
    const rows = await rest(
      'boom_answer_cache?select=id,kind,questions,chunk_ids,chunk_hash&status=eq.approved&order=created_at.desc&limit=3000',
    );
    const list = (Array.isArray(rows) ? rows : []) as CachedAnswer[];
    for (const e of list) e.keys = e.questions.map(cacheKey).filter(Boolean);
    cacheList = { at: Date.now(), ttl: 5 * 60_000, list };
  } catch {
    cacheList = { at: Date.now(), ttl: 60_000, list: [] };
  }
  return cacheList.list;
}

/** Trả câu đã duyệt nếu khớp; null = không có / lỗi → gọi GPT như thường. */
async function fromCache(
  r: { store_id: string; question: string; mode: string; chunk_ids: string[]; pack_version: number | null },
  user: string,
) {
  let hit;
  try {
    hit = findCached(await cachedAnswers(), r.question, r.mode === 'answer' ? 'guide' : 'advice', r.chunk_ids);
    if (!hit) return null;
    if (hit.entry.kind === 'guide') {
      const chunks = pickChunks(await helpPack(r.pack_version), hit.entry.chunk_ids);
      if (!chunks || (await chunkHash(chunks)) !== hit.entry.chunk_hash) return null; // bài đã đổi
    }
  } catch {
    return null;
  }
  try {
    const res = await rest('rpc/boom_cache_hit_v1', {
      method: 'POST',
      body: JSON.stringify({
        p_store: r.store_id,
        p_user: user,
        p_question: redact(r.question),
        p_cache_id: hit.entry.id,
        p_free_per_hour: QUOTA.p_unanswered_per_hour,
      }),
    }) as { ok: boolean; status: string; id?: string; answer?: string };
    if (res.ok && res.answer) {
      // Câu đã duyệt dùng chung mọi quán: cách gọi viết "{goi}" → điền đúng người đang hỏi ("Chị Lan"…)
      const answer = res.answer.includes('{goi}') ? res.answer.replaceAll('{goi}', goiNguoiHoi(await persona(user))) : res.answer;
      await writeFull({ log_id: res.id, store_id: r.store_id, user_id: user, source: 'gpt', tool: `cache:${r.mode}`,
        question: r.question, answer, chunk_ids: hit.entry.chunk_ids });
      return json(200, { answer, log_id: res.id, model: 'cache', cached: true });
    }
    if (res.status === 'retired') cacheList = null; // vừa bị gỡ → nạp lại lần sau
    if (res.status === 'inactive_store') return json(403, { error: 'STORE_INACTIVE' });
    return null; // bị gỡ / hết lượt bộ nhớ → đi đường GPT thường (hạn mức GPT riêng)
  } catch {
    return null;
  }
}

async function reserve(r: { store_id: string; question: string; chunk_ids: string[]; mode: string }, user: string) {
  return await rest('rpc/boom_ai_reserve_v1', {
    method: 'POST',
    body: JSON.stringify({
      p_store: r.store_id,
      p_user: user,
      p_question: redact(r.question),
      p_chunk_ids: r.chunk_ids,
      p_mode: r.mode,
      ...QUOTA,
      p_user_per_hour: tranMoiGio(r.store_id, QUOTA.p_user_per_hour, QUAN_THU),
    }),
  }) as { ok: boolean; status: string; id?: string; scope?: string };
}

async function finish(id: string, row: Record<string, unknown>) {
  try {
    await rest('rpc/boom_ai_finish_v1', {
      method: 'POST',
      body: JSON.stringify({
        p_id: id,
        p_status: row.status,
        p_answer: row.answer ?? null,
        p_model: row.model ?? MODEL,
        p_input_tokens: row.input_tokens ?? 0,
        p_output_tokens: row.output_tokens ?? 0,
        p_cost_usd: row.cost_usd ?? 0,
        p_latency_ms: row.latency_ms ?? null,
      }),
    });
  } catch {
    // ghi sổ lỗi không làm hỏng câu trả lời
  }
}

const STATUS_ERROR: Record<string, [number, string]> = {
  rate_limited: [429, 'RATE_LIMITED'],
  budget: [429, 'BUDGET_EXCEEDED'],
  inactive_store: [403, 'STORE_INACTIVE'],
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return json(405, { error: 'METHOD_NOT_ALLOWED' });
  const len = Number(req.headers.get('content-length') ?? '0');
  if (len > LIMITS.bodyMaxBytes) return json(413, { error: 'TOO_LARGE' });

  // Không có vé → 401 ngay, chưa đọc nội dung
  if (!(req.headers.get('authorization') ?? '').startsWith('Bearer ')) return json(401, { error: 'UNAUTHORIZED' });

  let body: unknown;
  try {
    const raw = await req.text();
    if (raw.length > LIMITS.bodyMaxBytes) return json(413, { error: 'TOO_LARGE' });
    body = JSON.parse(raw);
  } catch {
    return json(400, { error: 'BAD_REQUEST' });
  }

  // Trang quản trị: xem nguyên văn lời dặn đang chạy (chỉ vé quản trị + tài khoản quản trị riêng còn hiệu lực)
  if ((body as Record<string, unknown> | null)?.mode === 'admin_prompt') {
    if (!(await adminCaller(req))) return json(403, { error: 'FORBIDDEN' });
    return json(200, {
      // mã phiên bản lời dặn = 12 ký tự đầu SHA-256 của hai lời dặn (đổi lời dặn → đổi mã)
      model: MODEL, enabled: ENABLED, cache_on: CACHE_ON,
      logic_version: [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(ADVICE_PROMPT + SYSTEM_PROMPT)))]
        .map((b) => b.toString(16).padStart(2, '0')).join('').slice(0, 12),
      advice_prompt: ADVICE_PROMPT, guide_prompt: SYSTEM_PROMPT, refusal: REFUSAL,
    });
  }
  const user = await callerId(req);
  if (!user) return json(401, { error: 'UNAUTHORIZED' });

  // Thẻ thời tiết trên Trang chủ (07/11): không gọi GPT, không ghi sổ. Máy chủ đệm theo khu vực tối đa 3 tiếng.
  if ((body as Record<string, unknown> | null)?.mode === 'thoi_tiet') {
    const sid = (body as Record<string, unknown>).store_id;
    if (!isUuid(sid)) return json(400, { error: 'BAD_STORE' });
    try {
      if (!(await isMember(sid, user))) return json(403, { error: 'NOT_STORE_MEMBER' });
    } catch {
      return json(503, { error: 'SERVER_BUSY' });
    }
    if (!THOI_TIET) return json(200, { bat: false });
    const vt = await viTriQuan(sid);
    if (!vt) return json(200, { bat: true, vi_tri: null });
    const [w, nguon] = await Promise.all([layThoiTiet(vt, THOI_TIET), layNguon()]);
    return json(200, { bat: true, vi_tri: vt, thoi_tiet: w, nguon });
  }


  const parsed = parseRequest(body);
  if (!parsed.ok) return json(400, { error: parsed.error });
  const r = parsed.req;

  try {
    if (!(await isMember(r.store_id, user))) return json(403, { error: 'NOT_STORE_MEMBER' });
  } catch {
    return json(503, { error: 'SERVER_BUSY' });
  }

  // 'ask' (03/11): app chỉ gửi câu hỏi → máy chủ đọc kỳ, lấy số bằng vé của chính người hỏi (RLS) rồi đi đường tư vấn
  let kyHoi: string | undefined, askTag = '', khongXem: string[] = [], laChu = false, tenQuan: string | null = null;
  let huongDan: HelpChunk[] = [], hdLai = false, cachDung = false;
  let jwtHoi = ''; // lô C: đọc doanh thu từng ngày bằng vé của chính người hỏi
  // 08/11: app (không phải web) đi đường ask; tắt riêng bằng BOOM_ASK_TAT_APP=1 → 503, app tự quay về đường cũ
  if (r.mode === 'ask' && ASK_TAT_APP && (body as Record<string, unknown>).nen_tang !== 'web') return json(503, { error: 'ASK_OFF' });
  if (r.mode === 'ask') {
    if (r.chunk_ids.length) {
      // lệch bản hướng dẫn hoặc lỗi đọc: vẫn trả lời được, chỉ thiếu đoạn
      huongDan = await helpPack(r.pack_version).then((p) => pickChunks(p, r.chunk_ids) ?? []).catch(() => []);
      r.chunk_ids = []; // sổ và hạn mức tính như câu tư vấn
    } else if (noiTiepHuongDan(r.question)) {
      // lần 263: câu nối tiếp ngắn ("ở chỗ nào", "không thấy") app không tìm ra bài nào → dùng lại bài của lượt ngay trước
      const cu = await doanVuaDung(r.store_id, user);
      if (cu.length) huongDan = await helpPack(r.pack_version).then((p) => pickChunks(p, cu) ?? []).catch(() => []);
      hdLai = huongDan.length > 0;
    }
    // lần 265: câu CHỈ hỏi cách dùng app (app có gửi kèm bài hướng dẫn) → mô hình thường thay cho mô hình tư vấn đắt (~17 lần).
    // lần 266 (hỏi thử lần 265: câu "chấm công thế nào" chen dữ liệu ca làm của một nhân viên vào câu hướng dẫn): câu như vậy
    // KHÔNG lấy và không gửi số liệu quán, bộ nhớ quán, sổ tay — chỉ bài hướng dẫn.
    cachDung = huongDan.length > 0 && chiHoiCachDung(r.question);
    const jwt = (req.headers.get('authorization') ?? '').slice(7).trim();
    jwtHoi = jwt;
    try {
      const hq = r.history?.q ?? null;
      const so = cachDung ? null : await laySoChoCau({ sbUrl: SB_URL, anonKey: ANON_KEY, jwt, storeId: r.store_id, userId: user }, r.question, new Date(),
        !canGiuKy(r.question) ? hq : cauGiuKy(hq ? [hq] : []) ?? cauGiuKy(await cauVuaHoi(r.store_id, user, r.memory_age_s)));
      Object.assign(r, { mode: 'advice', facts: so?.facts ?? null, modules: so?.modules ?? null });
      kyHoi = so?.ky.nhan;
      khongXem = so?.khongXem ?? [];
      // 06/11: bài đăng để sót [Tên quán]; chỉ đọc khi cần viết, và người hỏi đã có quyền ở quán
      if (so && (so.facts || so.modules) && /vi[eế]t|b[aà]i đ[aă]ng|đ[aă]ng g[iì]|facebook|zalo|tiktok|caption|t[oờ] r[oơ]i|tin nh[aắ]n/i.test(r.question)) {
        tenQuan = await rest(`stores?select=name&id=eq.${r.store_id}&limit=1`, { signal: AbortSignal.timeout(1000) })
          .then((x) => (Array.isArray(x) && typeof x[0]?.name === 'string' ? x[0].name : null)).catch(() => null);
      }
      laChu = so?.laChu ?? false;
      askTag = `+ask${huongDan.length ? '+hd' : ''}${hdLai ? '+lai' : ''}${cachDung ? '+cd' : ''}${so?.dem ? '+dem' : ''}${so?.loi.length ? `+loi:${so.loi.join(',')}` : ''}`;
    } catch {
      return json(503, { error: 'SERVER_BUSY' });
    }
  }

  // 👍/👎 cho câu trả lời không gọi GPT → một dòng 'feedback' trong sổ (không tốn tiền; hạn mức "không tốn tiền").
  if (r.mode === 'feedback' && r.feedback) {
    try {
      const res = await rest('rpc/boom_feedback_v1', {
        method: 'POST',
        body: JSON.stringify({
          p_store: r.store_id,
          p_user: user,
          p_question: redact(r.question),
          p_answer: r.feedback.tool?.includes('chuoi') ? CHAIN_LOG_NOTE : r.feedback.tool?.includes('module') ? MODULE_LOG_NOTE : redact(r.feedback.answer),
          p_rating: r.feedback.rating,
          p_reason: r.feedback.reason ? redact(r.feedback.reason) : null,
          p_tool: r.feedback.tool,
          p_free_per_hour: QUOTA.p_unanswered_per_hour,
        }),
      }) as { ok: boolean; status: string; id?: string };
      if (res.ok) return json(200, { logged: true, log_id: res.id });
      const [code, err] = STATUS_ERROR[res.status] ?? [400, 'BAD_FEEDBACK'];
      return json(code, { error: err });
    } catch {
      return json(503, { error: 'SERVER_BUSY' });
    }
  }

  // Câu app tự trả (số liệu nhanh, hướng dẫn nguyên văn, chào hỏi…) → chỉ ghi lịch sử nguyên văn, không gọi GPT.
  if (r.mode === 'transcript' && r.transcript) {
    // Câu do app tự báo → nhãn luôn bắt đầu 'app:' (không giả được nhãn câu GPT / bộ nhớ đã duyệt — QC 26/10)
    const ok = await writeFull({ store_id: r.store_id, user_id: user, source: 'app',
      tool: `app:${(r.transcript.tool ?? 'khac').replace(/^app:/, '')}`.slice(0, 80),
      question: r.question, answer: r.transcript.answer });
    return json(200, { logged: ok });
  }

  // Luật: câu ngoài phạm vi → từ chối ngay, chỉ ghi sổ (hạn mức chung với câu không có hướng dẫn).
  const why = r.mode === 'answer' ? null : blockReason(r.question);
  if (why) {
    try {
      const res = await reserve({ ...r, mode: 'blocked', chunk_ids: [] }, user);
      // Chỉ ghi lịch sử khi sổ nhận (còn hạn mức) — gửi câu bị chặn liên tục không làm đầy bảng (QC 26/10)
      if (res.ok && res.id) {
        await writeFull({ log_id: res.id, store_id: r.store_id, user_id: user, source: 'gpt', tool: `boom_tu_choi:${why}`,
          question: r.question, answer: refusalFor(why) });
      }
    } catch {
      // ghi sổ lỗi không ảnh hưởng câu từ chối
    }
    return json(200, { answer: refusalFor(why), blocked: why });
  }

  // Câu Boom không tìm thấy hướng dẫn — chỉ ghi sổ (hàng chờ cải thiện, có hạn mức riêng), không gọi GPT.
  if (r.mode === 'log_only') {
    try {
      const res = await reserve(r, user);
      return json(200, { logged: res.status === 'no_context' });
    } catch {
      return json(503, { error: 'SERVER_BUSY' });
    }
  }

  // Câu kèm số liệu / lượt trước: câu trả lời tuỳ ngữ cảnh → không dùng bộ nhớ câu đã duyệt.
  if (CACHE_ON && !r.facts && !r.chain && !r.modules && !r.history) {
    const cached = await fromCache(r, user);
    if (cached) return cached;
  }

  if (!ENABLED || !OPENAI_KEY || !OPENAI_BASE) return json(503, { error: 'AI_DISABLED' });

  let chunks: HelpChunk[] | null = [];
  if (r.mode === 'answer') {
    try {
      chunks = pickChunks(await helpPack(r.pack_version), r.chunk_ids);
    } catch {
      return json(503, { error: 'SERVER_BUSY' });
    }
  }
  if (!chunks) return json(409, { error: 'HELP_PACK_MISMATCH' }); // app có bài mới hơn máy chủ → app trả nguyên văn

  let res;
  try {
    // lần 263: lượt "ask" ghi mã bài hướng dẫn đã dùng vào sổ (hàm giữ chỗ chỉ lưu, không tính hạn mức theo mã bài) để câu nối tiếp dùng lại
    res = await reserve(huongDan.length ? { ...r, chunk_ids: huongDan.map((c) => c.id) } : r, user);
  } catch {
    return json(503, { error: 'QUOTA_UNAVAILABLE' });
  }
  if (!res.ok || !res.id) {
    const [code, err] = STATUS_ERROR[res.status] ?? [503, 'QUOTA_UNAVAILABLE'];
    // scope = trần tiền bị chạm ('day' | 'month' | 'system') để app nói đúng "ngày mai" hay "tháng sau"; app cũ bỏ qua
    return json(code, { error: err, ...(typeof res.scope === 'string' ? { scope: res.scope } : {}) });
  }
  const logId = res.id;
  // Sổ ghi rõ lượt có số liệu quán / lượt trước: câu trả lời riêng của một quán, không duyệt vào bộ nhớ dùng chung.
  let kind = `${MODEL}${r.facts || r.chain || r.modules ? '+so_lieu' : ''}${r.chain ? '+chuoi' : ''}${r.modules ? '+module' : ''}${r.history ? '+ngu_canh' : ''}${askTag}`;

  // Trí nhớ cho câu tư vấn và câu hướng dẫn; lấy TRƯỚC khi gọi GPT —
  // dòng của lượt này đang 'pending' nên không tự nhắc lại chính mình.
  const since = memorySince(new Date(), r.memory_age_s);
  const [who, mem, viecCu] = await Promise.all([
    persona(user),
    // Cả câu hướng dẫn: câu nói tiếp ("dịch luôn mấy món còn lại") hay rơi vào chế độ hướng dẫn (QC 24/10)
    r.mode === 'advice' || r.mode === 'answer'
      ? recall(r.store_id, user, since)
      : Promise.resolve({ turns: [] as MemoryTurn[], hasData: false }),
    // chỉ câu tư vấn có số liệu: việc cũ đo được bằng số mới
    r.mode === 'advice' && (r.facts || r.modules) ? viecDaGoiY(r.store_id, user, since, laChu) : Promise.resolve([] as ViecCu[]),
  ]);
  if (locViecCu(r.question, viecCu, r.facts).length) kind += '+viec_cu';
  const memory = mem.turns;
  if (memory.length) kind += `+nho${mem.hasData && !kind.includes('so_lieu') ? '+so_lieu' : ''}`;
  const t0 = Date.now();
  const ac = new AbortController();
  const timer = setTimeout(() => ac.abort(), UPSTREAM_TIMEOUT_MS);
  // Thời tiết cho câu tư vấn có liên quan, và câu hướng dẫn có chữ rõ về thời tiết (09/11); lỗi thì bỏ, không chậm quá 4 giây
  let thoiTiet = '';
  if (THOI_TIET && ((r.mode === 'advice' && HOI_THOI_TIET.test(r.question)) || (r.mode === 'answer' && HOI_THOI_TIET_RO.test(r.question)))) {
    const vt = await viTriQuan(r.store_id);
    const w = vt ? await layThoiTiet(vt, THOI_TIET) : null;
    thoiTiet = vt ? thoiTietChoBoom(r.question, w, vt) : '';
    // lô A (lần 169–172): dòng tính sẵn ghép dự báo với số của quán
    const voiSo = thoiTiet ? thoiTietVoiSoQuan(w, r.facts ?? null, r.question, new Date(), r.modules ?? null) : '';
    if (voiSo) { thoiTiet += `\n${voiSo}`; kind += '+tt_so'; }
    // lô C (lần 176): "mưa thì quán bán sao" → lượng mưa 60 ngày qua (Apple, chỉ đệm trong bộ nhớ) × doanh thu từng ngày.
    // Chỉ khi người hỏi đã đọc được số bán hàng (r.facts), bằng vé của chính họ.
    if (thoiTiet && vt && jwtHoi && r.facts && HOI_MUA_BAN.test(r.question)) {
      const vn = new Date(Date.now() + 7 * 3600_000), d = (t: Date) => t.toISOString().slice(0, 10);
      const den = d(vn), tu = d(new Date(vn.getTime() - 60 * 86_400_000));
      const [mua, ban] = await Promise.all([
        layMuaDaQua(vt, THOI_TIET),
        docDoanhThuNgay({ sbUrl: SB_URL, anonKey: ANON_KEY, jwt: jwtHoi, storeId: r.store_id, userId: user }, `${tu}T00:00:00+07:00`, `${den}T00:00:00+07:00`),
      ]);
      const ls = muaLonVaDoanhThu(mua, ban);
      if (ls) { thoiTiet += `\n${ls}`; kind += '+mua_ls'; }
    }
    if (thoiTiet) kind += '+thoi_tiet';
  }
  // Bộ nhớ quán chỉ cho câu tư vấn; nhân viên chỉ thấy điều "cả quán"
  const boNhoDs = r.mode === 'advice' && !cachDung ? await docBoNho(r.store_id) : null;
  const laChuBN = boNhoDs ? (askTag ? laChu : await laChuQuan(r.store_id, user)) : false;
  // Lời khuyên tới ngày đo: chỉ chủ quán nhận báo kết quả (nhân viên thường không xem được số bán hàng)
  const ketQua = boNhoDs && laChuBN ? await doLoiKhuyen(r.store_id, user, (req.headers.get('authorization') ?? '').slice(7).trim()) : '';
  if (ketQua) kind += '+do_ket_qua';
  // 09/11 web Demo (quán bỏ qua bộ nhớ): "em nhớ gì về quán" → Boom nói "đang nhớ" rồi kể số bán hàng như trí nhớ
  // lần 245: lượt rút ghi nhớ chạy song song với lúc trả lời (chỉ ghi sau khi trả lời xong)
  const pRut = boNhoDs ? rutBoNho(laChuBN, r.question, boNhoDs) : null;
  const khongBoNho = r.mode === 'advice' && !boNhoDs && (laHoiNho(r.question) || lenhBoNho(r.question))
    ? 'BỘ NHỚ QUÁN: quán này CHƯA dùng bộ nhớ riêng của Bé Boom, nên Bé Boom chưa ghi nhớ điều gì về quán. Nói thẳng như vậy; KHÔNG nói "em đang nhớ", KHÔNG kể số bán hàng như điều đã nhớ.'
    : '';
  const boNho = [boNhoDs ? boNhoChoBoom(boNhoDs, laChuBN, r.question) : khongBoNho, ketQua].filter(Boolean).join('\n\n');
  if (boNho) kind += '+bo_nho';
  // hồ sơ để chọn bài theo vị trí / khách chính: điều chủ quán đã nói trong bộ nhớ (bộ nhớ tắt thì chỉ chọn theo câu hỏi)
  const soTay = SO_TAY && r.mode === 'advice' && !cachDung
    ? soTayChoBoom(chonBai(r.question, (boNhoDs ?? []).filter((g) => g.loai === 'su_that' && g.trang_thai === 'xac_nhan').map((g) => g.noi_dung).join('. ')))
    : '';
  if (soTay) kind += '+so_tay';
  const messages = buildMessages(r.question, chunks, who, { tenQuan, khongXem, laChu, huongDan, hdLai, facts: r.facts, chain: r.chain, modules: r.modules, history: r.history, memory, viecCu, thoiTiet, boNho, soTay });
  const dungTV = r.mode === 'advice' && !cachDung;
  const callGpt = (msgs: { role: string; content: string }[], signal: AbortSignal = ac.signal, nghi = REASONING) =>
    fetch(`${OPENAI_BASE}/chat/completions`, {
      method: 'POST',
      signal,
      headers: { Authorization: `Bearer ${OPENAI_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model: dungTV ? MODEL_TV : MODEL,
        // hướng dẫn 450 → 650: chép đủ bước (26/10)
        ...((n: number) => DOI_MOI ? { max_completion_tokens: n * 2, reasoning_effort: nghi } : { temperature: 0.2, max_tokens: n })(
          r.mode === 'advice' ? (loaiCau(r.question, !!r.history || (memory?.length ?? 0) > 0) === 'ke_hoach' ? 900 : 600) : 650,
        ),
        messages: msgs,
      }),
    });
  try {
    // lần 214: câu tư vấn chạy kèm một lượt 'low', chỉ chờ tới LOW_CHO_MS kể từ lúc gửi; lượt none vẫn chạy như cũ
    const songSong = r.mode === 'advice' && DOI_MOI && LOW_CHO_MS > 0 && REASONING !== 'low' && MODEL_TV === MODEL; // có mô hình tư vấn riêng thì không gọi song song
    if (dungTV && MODEL_TV !== MODEL) kind += '+t2';
    const acLow = new AbortController();
    const hetLow = setTimeout(() => acLow.abort(), LOW_CHO_MS);
    const pLow = songSong
      ? callGpt(messages, acLow.signal, 'low').then(async (x) => (x.ok ? await x.json() : (await x.body?.cancel(), null))).catch(() => null).finally(() => clearTimeout(hetLow))
      : (clearTimeout(hetLow), Promise.resolve(null));
    let up = await callGpt(messages);
    let phuIn = 0, phuOut = 0, tuLow = false;
    const dLow = await pLow;
    if (dLow && plainAnswer(String(dLow?.choices?.[0]?.message?.content ?? '')).trim()) {
      // lượt none đã xong: đọc token để tính đủ chi phí rồi bỏ câu trả lời của nó
      if (up.ok) { try { const d0 = await up.json(); phuIn = Number(d0?.usage?.prompt_tokens) || 0; phuOut = Number(d0?.usage?.completion_tokens) || 0; } catch { /* bỏ */ } } else await up.body?.cancel();
      up = new Response(JSON.stringify(dLow), { status: 200 });
      tuLow = true;
      kind += '+low';
    }
    let latency = Date.now() - t0;
    if (!up.ok) {
      await up.body?.cancel();
      // Không chép nội dung lỗi của OpenAI (có thể chứa thông tin tài khoản) — chỉ mã trạng thái.
      await finish(logId, { model: kind, status: 'error', latency_ms: latency, answer: `HTTP ${up.status}` });
      return json(502, { error: 'AI_UPSTREAM_ERROR' });
    }
    const data = await up.json();
    let answer = clipAnswer(plainAnswer(String(data?.choices?.[0]?.message?.content ?? '')));
    let inTok = Number(data?.usage?.prompt_tokens) || 0;
    let outTok = Number(data?.usage?.completion_tokens) || 0;
    inTok += phuIn; outTok += phuOut;
    // GPT tự từ chối câu tư vấn mà bộ lọc luật không chặn (vd "đàm phán đại lý", "chủ nhà tăng tiền thuê") → hỏi lại
    // MỘT lần kèm nhắc phạm vi; câu thật sự ngoài phạm vi thì GPT vẫn giữ câu từ chối (chấm cố vấn 24/10).
    // Chỉ câu có từ khoá kinh doanh, còn ≥ 4 giây; lần hỏi lại có hẹn giờ riêng, lỗi thì giữ câu trả lời + token lần 1.
    const left = UPSTREAM_TIMEOUT_MS - (Date.now() - t0);
    if (isScopeRefusal(answer) && looksBusiness(r.question) && left >= 4000) {
      const ac2 = new AbortController();
      const timer2 = setTimeout(() => ac2.abort(), Math.min(left, 8000));
      try {
        const again = await callGpt([
          ...messages.slice(0, 1),
          { role: 'system', content: RETRY_SCOPE_NOTE },
          ...messages.slice(1),
        ], ac2.signal);
        if (again.ok) {
          const d2 = await again.json();
          const a2 = clipAnswer(plainAnswer(String(d2?.choices?.[0]?.message?.content ?? '')));
          inTok += Number(d2?.usage?.prompt_tokens) || 0;
          outTok += Number(d2?.usage?.completion_tokens) || 0;
          if (a2) answer = a2;
        } else {
          await again.body?.cancel();
        }
      } catch {
        // hỏi lại lỗi / quá giờ → dùng câu trả lời + token của lần 1
      } finally {
        clearTimeout(timer2);
      }
      kind += '+retry';
      latency = Date.now() - t0;
    }
    // Tự kiểm (lần 41–42): số không có trong khối / không tính ra được, khuyên giảm giá món giá vốn cao, lộ tên dòng nội bộ
    // → hỏi lại GPT MỘT lần kèm danh sách lỗi. Còn ≥ 4 giây; lỗi / quá giờ thì giữ câu trả lời lần trước.
    const left2 = UPSTREAM_TIMEOUT_MS - (Date.now() - t0);
    const coSo = r.mode === 'advice' && !!(r.facts || r.modules || r.chain);
    // số trong đoạn hướng dẫn (14 ngày, Hotline…) không phải số bịa
    const refKiem = coSo ? `${soLieuGoc(r.question, { facts: r.facts, chain: r.chain, modules: r.modules, history: r.history, memory, viecCu })}\n${thoiTiet}\n${boNho}\n${huongDan.map((c) => c.text).join('\n')}` : '';
    const bad = coSo && left2 >= 4000 ? kiemTraLoi(answer, refKiem) : [];
    // lần 213 (59 cặp ghép: câu low GỐC hơn câu đã viết lại +0,31 ± 0,32): câu lấy từ lượt low thì không viết lại, chỉ ghi dấu
    if (bad.length && tuLow) kind += '+kiem_bo';
    if (bad.length && !tuLow) {
      const ac3 = new AbortController();
      const timer3 = setTimeout(() => ac3.abort(), Math.min(left2, 8000));
      try {
        const again = await callGpt([...messages, { role: 'assistant', content: answer }, { role: 'user', content: noteKiem(bad) }], ac3.signal);
        if (again.ok) {
          const d3 = await again.json();
          const a3 = clipAnswer(plainAnswer(String(d3?.choices?.[0]?.message?.content ?? '')));
          inTok += Number(d3?.usage?.prompt_tokens) || 0;
          outTok += Number(d3?.usage?.completion_tokens) || 0;
          if (a3) answer = a3;
        } else {
          await again.body?.cancel();
        }
      } catch {
        // hỏi lại lỗi / quá giờ → giữ câu trả lời trước
      } finally {
        clearTimeout(timer3);
      }
      kind += '+kiem_so';
      latency = Date.now() - t0;
    }
    // 09/11 lần 163: kỳ chưa có đơn mà viết lại vẫn dài / "giảm 100%" → chốt bằng mã
    if (refKiem) answer = gonKhiKhongDon(answer, refKiem);
    // Câu hướng dẫn app mà GPT đoán nút / chức năng "(nếu có…)" → không đưa bước bịa ra, nói thẳng chưa có hướng dẫn (QC 24/10)
    if (r.mode === 'answer' && guessesAppFeature(answer)) {
      answer = `Dạ ${goiNguoiHoi(who)} ơi, Bé Boom chưa thấy hướng dẫn cho việc này trong app ạ. ${goiNguoiHoi(who)} xem thử các mục hướng dẫn gần nhất hoặc gọi Hotline 0927 55 8888 nhé.`;
      kind += '+doan_nut';
    }
    const cost = costUsd(inTok, outTok, dungTV ? PRICES_TV : PRICES);
    if (!answer) {
      await finish(logId, { model: kind, status: 'error', latency_ms: latency, input_tokens: inTok, output_tokens: outTok, cost_usd: cost, answer: 'EMPTY' });
      return json(502, { error: 'AI_EMPTY_ANSWER' });
    }
    answer = ghiNguonThoiTiet(ghiApTay(ghiKy(boCauTiengAnh(answer, r.question), kyHoi, r.question)), !!thoiTiet);
    const refused = modelRefused(answer);
    if (pRut && boNhoDs && !refused) {
      // chờ lượt rút thêm tối đa 1,5 giây; chưa xong thì vẫn ghi nền, chỉ không báo được trong câu này
      const kqRut = await Promise.race([pRut, new Promise<'cham'>((x) => setTimeout(() => x('cham'), 1500))]);
      const dong = dongGhiNho(kqRut, boNhoDs, lenhBoNho(r.question), laChuBN);
      if (dong) { answer += `\n\n${dong}`; kind += '+ghi_nho'; }
    } else if (r.mode === 'advice' && !boNhoDs && !refused && lenhBoNho(r.question)) {
      // lần 246 (thử Demo sau lần 245): quán không bật bộ nhớ mà người hỏi nhờ nhớ / quên — mô hình có lúc hiểu thành câu tư vấn
      answer += '\n\nBộ nhớ quán của Bé Boom chưa bật cho quán này, nên em chưa ghi nhớ hay bỏ được điều này.';
      kind += '+khong_bo_nho';
    }
    await finish(logId, { model: kind, status: 'ok', answer: r.chain ? CHAIN_LOG_NOTE : r.modules ? MODULE_LOG_NOTE : answer, input_tokens: inTok, output_tokens: outTok, cost_usd: cost, latency_ms: latency });
    await writeFull({ log_id: logId, store_id: r.store_id, user_id: user, source: 'gpt',
      tool: refused ? 'boom_tu_choi:model' : `${r.mode}:${kind}`,
      question: r.question, answer: refused ? refusalFor('programming') : answer, chunk_ids: r.chunk_ids });
    if (refused) return json(200, { answer: refusalFor('programming'), blocked: 'model', log_id: logId });
    const coLam = boNhoDs && laChuBN ? traLoiCoLam(r.question) : null;
    if (boNhoDs) chayNen(Promise.all([pRut ? pRut.then((kq) => apBoNho(r.store_id, user, kq)).then(() => donBoNho(r.store_id)) : null, ghiLoiKhuyen(r.store_id, answer, r.facts), coLam ? ghiCoLam(r.store_id, user, coLam, logId) : null]).then(() => {}));
    return json(200, { answer, log_id: logId, model: MODEL, ky: kyHoi });
  } catch (e) {
    const timeout = e instanceof DOMException && e.name === 'AbortError';
    // OpenAI có thể vẫn tính tiền lượt quá giờ → ghi chi phí ước lượng (≈ 1 lượt)
    await finish(logId, { model: kind, status: 'error', latency_ms: Date.now() - t0, answer: timeout ? 'TIMEOUT' : 'NETWORK', cost_usd: 0.001 });
    return json(504, { error: timeout ? 'AI_TIMEOUT' : 'AI_NETWORK' });
  } finally {
    clearTimeout(timer);
  }
});
