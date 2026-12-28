/* EveryParrot - Live Supabase Client (v3)
   - Uses ONLY the publishable (browser-safe) key. Everything is protected by RLS.
   - Auth: Google OAuth + Kakao OAuth (email optional)
   - Data: passports / photos / collab_requests / board_posts / comments / likes
   - Storage: public bucket `parrot-media` (upload path: <user-uuid>/<file>)
   The page (index.html) renders everything; this file owns auth, data loading and writes,
   and reports state changes to `window.EP_APP.onServerState(snapshot)` / `onProviders(info)`. */
(function () {
  const SUPABASE_URL = "https://kwcxpgykzfjeqhhtywhu.supabase.co";
  const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_DO0TWqe3fKdCiWq70H16pw_t7pVRwHW";
  const ADMIN_EMAIL = "leenamil@gmail.com";
  const BUCKET = "parrot-media";
  const ROW_LIMIT = 1000;
  const DAILY_PHOTO_LIMIT = 5; // 1인 하루 사진 업로드 한도 (KST 자정 기준, 관리자 예외)
  const DAILY_BOARD_LIMIT = 10; // 1인 하루 게시글 작성 한도 (KST 자정 기준, 관리자 예외)
  const DAILY_PHOTO_MSG = "오늘은 사진을 5장까지 다 올리셨어요! 내일 다시 올려 주세요.";
  const DAILY_PHOTO_MSG_EN = "You've uploaded all 5 photos for today! Please come back tomorrow.";
  const DAILY_BOARD_MSG = "오늘은 게시판 글을 10개까지 다 쓰셨어요! 내일 다시 올려 주세요.";
  const DAILY_BOARD_MSG_EN = "You've written all 10 board posts for today! Please come back tomorrow.";
  const DAILY_COLLAB_LIMIT = 3; // 1인 하루 합동 영상 신청 한도 (KST 자정 기준, 관리자 예외)
  const DAILY_COLLAB_MSG = "오늘 신청 한도(3건)를 모두 사용했어요! 내일 다시 신청해 주세요.";
  const DAILY_COLLAB_MSG_EN = "You've used all 3 requests for today! Please come back tomorrow.";
  const COLLAB_DUP_MSG = "이미 같은 내용으로 신청하셨어요! 관리자 탭에서 확인해 주세요.";
  const COLLAB_DUP_MSG_EN = "You've already requested the same thing! Please check the Admin tab.";
  const COLLAB_DUP_WINDOW_MS = 10 * 60 * 1000; // 최근 10분 안의 같은 신청도 중복으로 간주
  const REF_STORAGE_KEY = "ep_ref_code"; // 친구 초대 링크(?ref=CODE)로 들어온 코드를 가입·로그인까지 잠깐 보관
  const REF_DAILY_CAP = 100; // 초대한 사람 1명당 하루(KST) 가입 보너스 한도 (서버 claim_referral 과 동일)

  /* Language helper — follows the site-wide language toggle (window.EP_LANG set by index.html) */
  function L(ko, en) {
    try { return window.EP_LANG === "en" ? en : ko; } catch (e) { return ko; }
  }

  /* 공개 작성자 이름 — 실명·이메일은 절대 저장하지 않는다.
     - 공지(관리자 글) → 운영진 / Team EveryParrot
     - 패스포트가 있으면 앵무새 이름 (승인 우선, 본인 대기 패스포트는 본인 것만)
     - 없으면 익명 집사 / Parrot Friend */
  function publicAuthorName(userId, opts) {
    const o = opts || {};
    const noticeLabel = L("운영진", "Team EveryParrot");
    if (o.isNotice) return noticeLabel;
    const uid = userId ? String(userId) : "";
    const rows = state.data && Array.isArray(state.data.passports) ? state.data.passports : [];
    const mine = rows.filter((r) => r && String(r.user_id) === uid && r.status !== "rejected" && String(r.name || "").trim());
    const approved = mine.find((r) => r.status === "approved");
    const ownPending = state.user && state.user.id === uid ? mine.find((r) => r.status === "pending") : null;
    const p = approved || ownPending;
    if (p) return String(p.name).trim().slice(0, 30);
    if (state.user && state.user.id === uid && state.isAdmin) return noticeLabel;
    return L("익명 집사", "Parrot Friend");
  }

  if (!window.supabase || typeof window.supabase.createClient !== "function") {
    console.warn("[EveryParrot] Supabase SDK failed to load.");
    window.EP_SUPABASE = {
      available: false,
      signInWithGoogle: async () => ({ error: { message: L("Supabase SDK를 불러오지 못했어요.", "Couldn't load the Supabase SDK.") } }),
      signInWithKakao: async () => ({ error: { message: L("Supabase SDK를 불러오지 못했어요.", "Couldn't load the Supabase SDK.") } }),
      getMyReferral: async () => null,
      refreshReferral: async () => null,
      claimReferral: async () => ({ status: "unavailable", recorded: false, rewarded: false, reward: 0 }),
    };
    return;
  }

  const client = window.supabase.createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true,
    },
  });

  function emptyData() {
    return { passports: [], photos: [], collabRequests: [], boardPosts: [], comments: [], likes: [], admins: [] };
  }

  const state = {
    live: false, // Data API reachable (read check)
    session: null,
    user: null,
    isAdmin: false,
    isOwner: false, // 대표 관리자 (ADMIN_EMAIL) — 관리자 명단 추가/해제 가능
    googleEnabled: true,
    kakaoEnabled: true, // default visible; refreshed from /auth/v1/settings
    data: emptyData(),
    referral: null, // 내 친구 초대 현황 { uid, code, total_signups, today_signups, total_passports, total_points_earned }
    errors: [],
  };

  /* ---------- error helpers ---------- */
  function friendlyError(error) {
    const code = error && (error.code || error.statusCode || error.status);
    const msg = (error && error.message) || String(error || "");
    if (/row-level security/i.test(msg)) return L("권한이 없어 이 작업을 할 수 없어요. 로그인 상태를 확인해 주세요.", "You don't have permission for this. Please check your sign-in.");
    if (String(code) === "42501" || /permission denied/i.test(msg)) {
      return L("DB 권한 설정이 필요해요. 관리자에게 알려 주세요. (Supabase GRANT)", "Database permissions need to be configured. Please tell the admin. (Supabase GRANT)");
    }
    if (String(code) === "23514" || /check constraint/i.test(msg)) return L("입력한 내용이 형식과 맞지 않아요. 글자 수를 확인해 주세요.", "The input format isn't valid. Please check the character count.");
    if (String(code) === "23505" || /duplicate key/i.test(msg)) return L("이미 처리된 요청이에요.", "This request was already processed.");
    if (String(code) === "23503" || /foreign key/i.test(msg)) return L("연결된 항목을 찾을 수 없어요. 새로고침 후 다시 시도해 주세요.", "The linked item couldn't be found. Please refresh and try again.");
    if (String(code) === "PGRST116") return L("항목을 찾을 수 없어요. 새로고침 후 다시 시도해 주세요.", "The item couldn't be found. Please refresh and try again.");
    if (String(code) === "PGRST301" || /JWT/i.test(msg)) return L("로그인이 만료됐어요. 다시 로그인해 주세요.", "Your session expired. Please sign in again.");
    if (/Failed to fetch|NetworkError|network/i.test(msg)) return L("인터넷 연결을 확인하고 다시 시도해 주세요.", "Please check your internet connection and try again.");
    return msg ? L("저장하지 못했어요: ", "Couldn't save: ") + msg : L("저장하지 못했어요. 잠시 후 다시 시도해 주세요.", "Couldn't save. Please try again in a moment.");
  }

  /* ---------- state + notify ---------- */
  function snapshot() {
    return {
      live: state.live,
      session: state.session,
      user: state.user,
      isAdmin: state.isAdmin,
      isOwner: state.isOwner,
      googleEnabled: state.googleEnabled,
      kakaoEnabled: state.kakaoEnabled,
      data: state.data,
      referral: state.referral,
      errors: state.errors,
    };
  }
  function notifyApp() {
    try {
      if (window.EP_APP && typeof window.EP_APP.onServerState === "function") {
        window.EP_APP.onServerState(snapshot());
      }
    } catch (e) {
      console.error("[EveryParrot] EP_APP.onServerState failed", e);
    }
  }
  function notifyProviders() {
    try {
      if (window.EP_APP && typeof window.EP_APP.onProviders === "function") {
        window.EP_APP.onProviders({ google: state.googleEnabled, kakao: state.kakaoEnabled });
      }
    } catch (e) {
      console.error("[EveryParrot] EP_APP.onProviders failed", e);
    }
  }

  /* 관리자 판정: public.is_admin() RPC (public.admins 테이블 기준, 최대 5명) — 실패 시 대표 이메일로 폴백 */
  async function setSession(session) {
    state.session = session || null;
    state.user = state.session && state.session.user ? state.session.user : null;
    const email = state.user && state.user.email ? String(state.user.email).trim().toLowerCase() : "";
    state.isOwner = !!email && email === ADMIN_EMAIL;
    let admin = state.isOwner;
    if (state.user) {
      try {
        const { data, error } = await client.rpc("is_admin");
        if (!error && typeof data === "boolean") admin = data;
        else if (error) console.warn("[EveryParrot] is_admin rpc failed, fallback to email:", error.message || error);
      } catch (e) {
        console.warn("[EveryParrot] is_admin rpc error, fallback to email:", e);
      }
    } else {
      admin = false;
    }
    state.isAdmin = !!admin;
  }

  function requireUser() {
    return state.session && state.user ? state.user : null;
  }

  /* ---------- URL cleanup after OAuth redirect ---------- */
  function cleanAuthUrl() {
    try {
      const url = new URL(window.location.href);
      let changed = false;
      ["code", "state", "error", "error_code", "error_description"].forEach((p) => {
        if (url.searchParams.has(p)) {
          url.searchParams.delete(p);
          changed = true;
        }
      });
      const hashBody = url.hash.replace(/^#/, "");
      if (/(^|&)(access_token|refresh_token|provider_token|provider_refresh_token|token_type|expires_in|expires_at|type)=/.test(hashBody)) {
        url.hash = "";
        changed = true;
      }
      if (changed) window.history.replaceState(null, "", url.pathname + url.search + url.hash);
    } catch (e) {
      /* ignore */
    }
  }

  /* ---------- reads ---------- */
  async function fetchTable(name, orderCol, ascending) {
    try {
      let q = client.from(name).select("*").limit(ROW_LIMIT);
      if (orderCol) q = q.order(orderCol, { ascending: !!ascending });
      const { data, error } = await q;
      if (error) {
        state.errors.push({ table: name, code: error.code || "", message: error.message || String(error) });
        console.warn("[EveryParrot] load failed:", name, error.message || error);
        return [];
      }
      return Array.isArray(data) ? data : [];
    } catch (e) {
      state.errors.push({ table: name, code: "", message: (e && e.message) || String(e) });
      console.warn("[EveryParrot] load error:", name, e);
      return [];
    }
  }

  async function loadAll() {
    state.errors = [];
    const [passports, photos, collabRequests, boardPosts, comments, likes] = await Promise.all([
      fetchTable("passports", "no_seq", true),
      fetchTable("photos", "created_at", false),
      fetchTable("collab_requests", "created_at", false),
      fetchTable("board_posts", "created_at", false),
      fetchTable("comments", "created_at", true),
      fetchTable("likes", "created_at", false),
    ]);
    const admins = state.isAdmin ? await fetchTable("admins", "created_at", true) : [];
    state.data = { passports, photos, collabRequests, boardPosts, comments, likes, admins };
    return state.data;
  }

  async function refreshAll() {
    try {
      const { data } = await client.auth.getSession();
      await setSession(data ? data.session : null);
    } catch (e) {
      console.warn("[EveryParrot] getSession failed", e);
    }
    if (state.live) await loadAll();
    await syncReferral();
    notifyApp();
    return snapshot();
  }

  /* ---------- providers (Google / Kakao availability) ---------- */
  async function refreshProviders() {
    try {
      const res = await fetch(SUPABASE_URL + "/auth/v1/settings", { headers: { apikey: SUPABASE_PUBLISHABLE_KEY } });
      if (!res.ok) return null;
      const json = await res.json();
      const ext = (json && json.external) || {};
      state.googleEnabled = ext.google !== false;
      state.kakaoEnabled = !!ext.kakao;
      notifyProviders();
      return { google: state.googleEnabled, kakao: state.kakaoEnabled };
    } catch (e) {
      console.warn("[EveryParrot] auth settings failed", e);
      return null;
    }
  }

  /* ---------- writes ---------- */
  async function run(query) {
    try {
      const { data, error } = await query;
      if (error) {
        console.warn("[EveryParrot] write failed:", error);
        return { ok: false, error, message: friendlyError(error) };
      }
      return { ok: true, data, error: null, message: "" };
    } catch (error) {
      console.warn("[EveryParrot] write error:", error);
      return { ok: false, error, message: friendlyError(error) };
    }
  }

  async function afterWrite(res) {
    if (res && res.ok) {
      if (state.live) await loadAll();
      notifyApp();
    }
    return res;
  }

  async function uploadParrotImage(file) {
    const user = requireUser();
    if (!user) throw new Error(L("로그인이 필요해요.", "Please sign in."));
    const name = (file && file.name) || "photo.jpg";
    const safeExt = String(name).split(".").pop().toLowerCase().replace(/[^a-z0-9]/g, "") || "jpg";
    const path = user.id + "/" + Date.now() + "-" + Math.random().toString(36).slice(2, 8) + "." + safeExt;
    const { error } = await client.storage.from(BUCKET).upload(path, file, {
      cacheControl: "3600",
      upsert: false,
      contentType: (file && file.type) || "image/jpeg",
    });
    if (error) {
      console.warn("[EveryParrot] storage upload failed:", error);
      throw new Error(friendlyError(error));
    }
    const { data } = client.storage.from(BUCKET).getPublicUrl(path);
    return data.publicUrl;
  }

  /* ----- passports ----- */
  async function createPassport(fields) {
    const user = requireUser();
    if (!user) return { ok: false, message: L("로그인이 필요해요.", "Please sign in.") };
    const row = {
      user_id: user.id,
      name: fields.name,
      breed_age: fields.breed_age,
      region: fields.region || "",
      country: fields.country || "KR",
      country_other: fields.country_other || "",
      intro: fields.intro,
      greeting: fields.greeting || "",
      social_url: fields.social_url || "",
      ai_consent: !!fields.ai_consent,
      img_url: fields.img_url,
      status: "pending",
    };
    const res = await run(client.from("passports").insert(row).select().single());
    return afterWrite(res);
  }

  async function setPassportStatus(id, status) {
    if (["pending", "approved", "rejected"].indexOf(status) < 0) return { ok: false, message: L("잘못된 상태예요.", "Invalid status.") };
    const res = await run(client.from("passports").update({ status }).eq("id", id).select("id,status"));
    if (res.ok && Array.isArray(res.data) && res.data.length === 0) {
      return { ok: false, message: L("권한이 없거나 찾을 수 없는 항목이에요.", "You don't have permission, or the item couldn't be found.") };
    }
    return afterWrite(res);
  }

  async function deletePassport(id) {
    // 패스포트를 지우면 연결된 사진 행도 ON DELETE CASCADE 로 함께 지워진다.
    // DB 삭제 뒤에는 주소를 되찾을 수 없으므로, 지우기 전에 패스포트와 연결 사진의 img_url·user_id 를 모아 둔다.
    const candidates = [];
    if (id) {
      try {
        const { data: row, error: readErr } = await client.from("passports").select("img_url, user_id").eq("id", id).maybeSingle();
        if (readErr) console.warn("[EveryParrot] passport read before delete failed:", readErr.message || readErr);
        else if (row && row.img_url && row.user_id) candidates.push({ url: row.img_url, userId: row.user_id });
      } catch (e) {
        console.warn("[EveryParrot] passport read before delete error:", e);
      }
      try {
        const { data: linked, error: linkedErr } = await client.from("photos").select("img_url, user_id").eq("passport_id", id);
        if (linkedErr) console.warn("[EveryParrot] linked photo read before delete failed:", linkedErr.message || linkedErr);
        else if (Array.isArray(linked)) {
          for (let i = 0; i < linked.length; i++) {
            const ph = linked[i];
            if (ph && ph.img_url && ph.user_id) candidates.push({ url: ph.img_url, userId: ph.user_id });
          }
        }
      } catch (e) {
        console.warn("[EveryParrot] linked photo read before delete error:", e);
      }
    }
    const res = await run(client.from("passports").delete().eq("id", id).select("id"));
    if (res.ok && Array.isArray(res.data) && res.data.length === 0) {
      return { ok: false, message: L("권한이 없거나 이미 삭제된 항목이에요.", "You don't have permission, or it was already deleted.") };
    }
    // DB 삭제가 끝난 뒤, 패스포트·연결 사진의 파일 중 어디에서도 더 쓰지 않는 파일만 저장소에서 지운다.
    if (res.ok && candidates.length) {
      await removeDeletedImageFiles(candidates);
    }
    return afterWrite(res);
  }

  /* ---------- daily limits (KST midnight) ---------- */
  function startOfTodayKSTISO() {
    const now = new Date();
    const kstNow = new Date(now.getTime() + 9 * 3600 * 1000);
    const utcMidnightKst = Date.UTC(kstNow.getUTCFullYear(), kstNow.getUTCMonth(), kstNow.getUTCDate()) - 9 * 3600 * 1000;
    return new Date(utcMidnightKst).toISOString();
  }
  async function countMyToday(table) {
    const user = requireUser();
    if (!user) return 0;
    try {
      const { count, error } = await client
        .from(table)
        .select("id", { count: "exact", head: true })
        .eq("user_id", user.id)
        .gte("created_at", startOfTodayKSTISO());
      if (error) {
        console.warn("[EveryParrot] countMyToday failed:", table, error.message || error);
        return 0;
      }
      return typeof count === "number" ? count : 0;
    } catch (e) {
      console.warn("[EveryParrot] countMyToday error:", table, e);
      return 0;
    }
  }

  /* ----- photos (로그인한 회원이 올리면 바로 공개: status 'approved', 하루 5장) ----- */
  async function createPhoto(fields) {
    const user = requireUser();
    if (!user) return { ok: false, message: L("로그인이 필요해요.", "Please sign in.") };
    if (!state.isAdmin) {
      const today = await countMyToday("photos");
      if (today >= DAILY_PHOTO_LIMIT) return { ok: false, limitReached: true, message: L(DAILY_PHOTO_MSG, DAILY_PHOTO_MSG_EN) };
    }
    const row = {
      user_id: user.id,
      passport_id: fields.passport_id,
      title: fields.title,
      caption: fields.caption || "",
      img_url: fields.img_url,
      status: fields.status === "pending" ? "pending" : "approved",
    };
    const res = await run(client.from("photos").insert(row).select().single());
    return afterWrite(res);
  }

  async function setPhotoStatus(id, status) {
    if (["pending", "approved", "rejected"].indexOf(status) < 0) return { ok: false, message: L("잘못된 상태예요.", "Invalid status.") };
    const res = await run(client.from("photos").update({ status }).eq("id", id).select("id,status"));
    if (res.ok && Array.isArray(res.data) && res.data.length === 0) {
      return { ok: false, message: L("권한이 없거나 찾을 수 없는 항목이에요.", "You don't have permission, or the item couldn't be found.") };
    }
    return afterWrite(res);
  }

  /* 공개 스토리지 URL(.../storage/v1/object/public/parrot-media/<path>) → 버킷 안 상대경로.
     이 프로젝트 Supabase Storage 주소가 아니거나 다른 버킷·상위 경로(..)·잘못된 인코딩·외부 주소
     (everyparrot.com/images/ 포함)이면 빈 문자열을 돌려 건너뛴다. */
  function storagePathFromPublicUrl(url) {
    if (!url || typeof url !== "string") return "";
    try {
      const u = new URL(url, window.location.origin);
      if (u.protocol !== "https:" || u.origin !== SUPABASE_URL) return "";
      const prefix = "/storage/v1/object/public/" + BUCKET + "/";
      if (u.pathname.indexOf(prefix) !== 0) return "";
      const parts = u.pathname.slice(prefix.length).split("/");
      const decoded = [];
      for (let i = 0; i < parts.length; i++) {
        let seg = "";
        try { seg = decodeURIComponent(parts[i]); } catch (e) { return ""; }
        if (!seg || seg === "." || seg === ".." || /[\\/\u0000-\u001f]/.test(seg)) return "";
        decoded.push(seg);
      }
      return decoded.join("/");
    } catch (e) {
      return "";
    }
  }

  /* 후보 url 이 이 프로젝트 parrot-media 주소이고, 경로의 첫 폴더가 그 행의 user_id 와 같을 때만 버킷 안 경로를 돌려준다.
     남의 폴더·외부 주소·everyparrot.com/images/ 는 절대 지우지 않는다. */
  function ownedStoragePath(url, userId) {
    const uid = userId ? String(userId) : "";
    if (!uid) return "";
    const path = storagePathFromPublicUrl(url);
    if (!path) return "";
    const seg = path.split("/");
    if (seg.length < 2 || seg[0] !== uid) return "";
    return path;
  }

  /* 삭제한 행의 img_url 이 passports·photos 두 테이블 어디에도 남아 있지 않은지 정확히 센다.
     두 조회가 모두 성공했을 때만 합계(0 이상)를 돌려주고, 실패·예외면 null(→ 파일 유지). */
  async function countImgUrlReferences(url) {
    try {
      const [pp, ph] = await Promise.all([
        client.from("passports").select("id", { count: "exact", head: true }).eq("img_url", url),
        client.from("photos").select("id", { count: "exact", head: true }).eq("img_url", url),
      ]);
      if (!pp || pp.error) {
        console.warn("[EveryParrot] reference check failed (passports):", url, (pp && pp.error && pp.error.message) || (pp && pp.error));
        return null;
      }
      if (!ph || ph.error) {
        console.warn("[EveryParrot] reference check failed (photos):", url, (ph && ph.error && ph.error.message) || (ph && ph.error));
        return null;
      }
      if (typeof pp.count !== "number" || typeof ph.count !== "number") {
        console.warn("[EveryParrot] reference check returned no count:", url);
        return null;
      }
      return pp.count + ph.count;
    } catch (e) {
      console.warn("[EveryParrot] reference check error:", url, e);
      return null;
    }
  }

  /* DB 삭제가 끝난 뒤 후보(각 행의 img_url + user_id)마다 남은 참조가 0일 때만 parrot-media 실제 파일을 지운다.
     참조가 남았거나 조회·Storage API 가 실패해도 화면의 DB 삭제 결과(ok)는 그대로 유지한다. */
  async function removeDeletedImageFiles(candidates) {
    const checked = {};
    const list = Array.isArray(candidates) ? candidates : [];
    for (let i = 0; i < list.length; i++) {
      const c = list[i] || {};
      const path = ownedStoragePath(c.url, c.userId);
      if (!path || checked[path]) continue;
      checked[path] = true;
      const remaining = await countImgUrlReferences(c.url);
      if (remaining === null) {
        console.warn("[EveryParrot] storage remove skipped (reference check failed):", path);
        continue;
      }
      if (remaining > 0) continue; // 다른 패스포트·사진 행이 아직 같은 파일을 씀 → 남겨 둔다
      try {
        const { data: removed, error: rmErr } = await client.storage.from(BUCKET).remove([path]);
        if (rmErr) {
          console.warn("[EveryParrot] storage remove failed:", path, rmErr.message || rmErr);
          continue;
        }
        const hit = Array.isArray(removed) && removed.some(function (r) { return r && String(r.name || "") === path; });
        if (!hit) console.warn("[EveryParrot] storage remove returned no removed file:", path, removed);
      } catch (e) {
        console.warn("[EveryParrot] storage remove error:", path, e);
      }
    }
  }

  async function deletePhoto(id, imageUrl) {
    // DB 행을 지우면 사진 주소·주인을 다시 알 수 없으므로, 지우기 전에 img_url 과 user_id 를 확보한다.
    let imgUrl = "";
    let rowUserId = "";
    if (id) {
      try {
        const { data: row, error: readErr } = await client.from("photos").select("img_url, user_id").eq("id", id).maybeSingle();
        if (readErr) console.warn("[EveryParrot] photo read before delete failed:", readErr.message || readErr);
        else if (row) {
          if (row.img_url) imgUrl = row.img_url;
          if (row.user_id) rowUserId = row.user_id;
        }
      } catch (e) {
        console.warn("[EveryParrot] photo read before delete error:", e);
      }
    }
    // 호출부가 넘긴 주소는 DB 행에서 img_url 을 못 읽었을 때만 대신 쓴다 (주인 user_id 는 DB 행 값만 믿는다)
    if (!imgUrl && rowUserId && typeof imageUrl === "string") imgUrl = imageUrl;
    const res = await run(client.from("photos").delete().eq("id", id).select("id"));
    if (res.ok && Array.isArray(res.data) && res.data.length === 0) {
      return { ok: false, message: L("권한이 없거나 이미 삭제된 항목이에요.", "You don't have permission, or it was already deleted.") };
    }
    // DB 삭제가 끝난 뒤, 패스포트·사진 어디에서도 더 쓰지 않는 파일만 저장소에서 지운다.
    // 참조가 남았거나 조회·저장소 삭제가 실패해도 화면의 사진 삭제는 그대로 성공 처리한다.
    if (res.ok && imgUrl && rowUserId) {
      await removeDeletedImageFiles([{ url: imgUrl, userId: rowUserId }]);
    }
    return afterWrite(res);
  }

  /* ----- board posts ----- */
  async function createBoardPost(fields) {
    const user = requireUser();
    if (!user) return { ok: false, message: L("로그인이 필요해요.", "Please sign in.") };
    if (!state.isAdmin) {
      const today = await countMyToday("board_posts");
      if (today >= DAILY_BOARD_LIMIT) return { ok: false, limitReached: true, message: L(DAILY_BOARD_MSG, DAILY_BOARD_MSG_EN) };
    }
    const category = fields.category || "수다";
    const row = {
      user_id: user.id,
      // 작성자 이름은 클라이언트가 넘긴 값을 믿지 않고 서버 상태(패스포트)로 다시 계산한다 (실명·이메일 저장 금지)
      author_name: publicAuthorName(user.id, { isNotice: state.isAdmin && category === "공지" }),
      category,
      title: fields.title,
      body: fields.body,
    };
    const res = await run(client.from("board_posts").insert(row).select().single());
    return afterWrite(res);
  }

  async function deleteBoardPost(id) {
    const res = await run(client.from("board_posts").delete().eq("id", id).select("id"));
    if (res.ok && Array.isArray(res.data) && res.data.length === 0) {
      return { ok: false, message: L("권한이 없거나 이미 삭제된 글이에요.", "You don't have permission, or the post was already deleted.") };
    }
    return afterWrite(res);
  }

  /* ----- comments ----- */
  async function createComment(fields) {
    const user = requireUser();
    if (!user) return { ok: false, message: L("로그인이 필요해요.", "Please sign in.") };
    const row = {
      user_id: user.id,
      target_type: fields.target_type,
      target_id: String(fields.target_id),
      // 작성자 이름은 실명·이메일이 아닌 패스포트 앵무새 이름(없으면 익명 집사)으로만 저장한다
      author_name: publicAuthorName(user.id),
      body: String(fields.body || "").slice(0, 30),
    };
    const res = await run(client.from("comments").insert(row).select().single());
    return afterWrite(res);
  }

  async function deleteComment(id) {
    const res = await run(client.from("comments").delete().eq("id", id).select("id"));
    if (res.ok && Array.isArray(res.data) && res.data.length === 0) {
      return { ok: false, message: L("권한이 없거나 이미 삭제된 댓글이에요.", "You don't have permission, or the comment was already deleted.") };
    }
    return afterWrite(res);
  }

  /* ----- likes ----- */
  async function setLike(fields) {
    const user = requireUser();
    if (!user) return { ok: false, message: L("로그인이 필요해요.", "Please sign in.") };
    const targetType = fields.target_type;
    const targetId = String(fields.target_id);
    if (fields.like) {
      const res = await run(
        client.from("likes").insert({ user_id: user.id, target_type: targetType, target_id: targetId }).select("id")
      );
      if (!res.ok) {
        const code = res.error && res.error.code;
        if (code === "23505") {
          await afterWrite({ ok: true });
          return { ok: true, data: [], message: "" };
        }
        return res;
      }
      return afterWrite(res);
    }
    const res = await run(
      client
        .from("likes")
        .delete()
        .eq("user_id", user.id)
        .eq("target_type", targetType)
        .eq("target_id", targetId)
        .select("id")
    );
    return afterWrite(res);
  }

  /* ----- admins (최대 5명, 대표 관리자만 추가/해제) ----- */
  async function addAdmin(email, note) {
    if (!state.isOwner) return { ok: false, message: L("대표 관리자만 관리자를 추가할 수 있어요.", "Only the owner admin can add admins.") };
    const e = String(email || "").trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e)) return { ok: false, message: L("이메일 주소를 정확히 입력해 주세요.", "Please enter a valid email address.") };
    if (e === ADMIN_EMAIL) return { ok: false, message: L("대표 관리는 이미 등록돼 있어요.", "The owner admin is already registered.") };
    const existing = (state.data.admins || []).some((a) => String(a.email || "").toLowerCase() === e);
    if (existing) return { ok: false, message: L("이미 등록된 관리자예요.", "This admin is already registered.") };
    if ((state.data.admins || []).length >= 5) return { ok: false, message: L("최대 5명까지 등록할 수 있어요.", "You can register up to 5 admins.") };
    const res = await run(
      client.from("admins").insert({ email: e, role: "admin", note: String(note || "").slice(0, 100) }).select("email,role")
    );
    if (!res.ok) {
      const code = res.error && res.error.code;
      const msg = String((res.error && res.error.message) || "");
      if (code === "23505") return { ok: false, message: L("이미 등록된 관리자예요.", "This admin is already registered.") };
      if (/최대|5명|max|limit|too many|admins/i.test(msg)) return { ok: false, message: L("최대 5명까지 등록할 수 있어요.", "You can register up to 5 admins.") };
      return res;
    }
    return afterWrite(res);
  }

  async function removeAdmin(email) {
    if (!state.isOwner) return { ok: false, message: L("대표 관리자만 관리자를 해제할 수 있어요.", "Only the owner admin can remove admins.") };
    const e = String(email || "").trim().toLowerCase();
    if (e === ADMIN_EMAIL) return { ok: false, message: L("대표 관리는 해제할 수 없어요.", "The owner admin can't be removed.") };
    const res = await run(client.from("admins").delete().eq("email", e).select("email"));
    if (res.ok && Array.isArray(res.data) && res.data.length === 0) {
      return { ok: false, message: L("권한이 없거나 찾을 수 없는 관리자예요.", "You don't have permission, or the admin couldn't be found.") };
    }
    return afterWrite(res);
  }

  /* ----- collab requests ----- */
  function normalizeCollabDialogue(s) {
    return String(s || "").trim().toLowerCase().replace(/\s+/g, " ");
  }
  /* 같은 (내 패스포트, 친구 패스포트, 정규화한 대사) 신청이 이미 대기 중이거나 최근 몇 분 안에 들어와 있으면 그 행을 돌려줌 */
  async function findDuplicateCollabRequest(userId, myPassportId, targetPassportId, dialogue) {
    try {
      const { data, error } = await client
        .from("collab_requests")
        .select("id, my_passport_id, target_passport_id, dialogue, status, created_at")
        .eq("user_id", userId)
        .order("created_at", { ascending: false })
        .limit(100);
      if (error) {
        console.warn("[EveryParrot] findDuplicateCollabRequest failed:", error.message || error);
        return null;
      }
      const norm = normalizeCollabDialogue(dialogue);
      const now = Date.now();
      for (const r of (Array.isArray(data) ? data : [])) {
        if (String(r.my_passport_id) !== String(myPassportId) || String(r.target_passport_id) !== String(targetPassportId)) continue;
        if (normalizeCollabDialogue(r.dialogue) !== norm) continue;
        const t = r.created_at ? new Date(r.created_at).getTime() : 0;
        if (r.status === "pending" || (t && now - t <= COLLAB_DUP_WINDOW_MS)) return r;
      }
      return null;
    } catch (e) {
      console.warn("[EveryParrot] findDuplicateCollabRequest error:", e);
      return null;
    }
  }
  async function createCollabRequest(fields) {
    const user = requireUser();
    if (!user) return { ok: false, message: L("로그인이 필요해요.", "Please sign in.") };
    const dialogue = String(fields.dialogue || "").trim();
    if (!state.isAdmin) {
      const today = await countMyToday("collab_requests");
      if (today >= DAILY_COLLAB_LIMIT) return { ok: false, limitReached: true, message: L(DAILY_COLLAB_MSG, DAILY_COLLAB_MSG_EN) };
    }
    const dup = await findDuplicateCollabRequest(user.id, fields.my_passport_id, fields.target_passport_id, dialogue);
    if (dup) return { ok: false, duplicate: true, message: L(COLLAB_DUP_MSG, COLLAB_DUP_MSG_EN), existing: dup };
    const row = {
      user_id: user.id,
      my_passport_id: fields.my_passport_id,
      target_passport_id: fields.target_passport_id,
      dialogue: dialogue,
      youtube_url: fields.youtube_url || "",
      status: "pending",
    };
    const res = await run(client.from("collab_requests").insert(row).select().single());
    return afterWrite(res);
  }

  async function setCollabRequestStatus(id, status) {
    if (["pending", "approved", "published", "rejected"].indexOf(status) < 0) return { ok: false, message: L("잘못된 상태예요.", "Invalid status.") };
    const res = await run(client.from("collab_requests").update({ status }).eq("id", id).select("id,status"));
    if (res.ok && Array.isArray(res.data) && res.data.length === 0) {
      return { ok: false, message: L("권한이 없거나 찾을 수 없는 항목이에요.", "You don't have permission, or the item couldn't be found.") };
    }
    return afterWrite(res);
  }

  /* ---------- friend referral (?ref=CODE invite link) ----------
     - 페이지에 ?ref=<8자리 코드> 가 있으면 localStorage(ep_ref_code)에 저장해 두고 주소창에서는 지운다.
     - 로그인한 회원이면 로그인 직후 claim_referral(code) 를 1회 호출하고, 서버가 답하면 보관 코드를 지운다.
     - 마이페이지 '친구 초대하기' 카드용 내 코드·현황은 get_or_create_my_referral() 로 불러온다. */
  function captureReferralFromUrl() {
    try {
      const url = new URL(window.location.href);
      const raw = url.searchParams.get("ref");
      if (!raw) return;
      const code = String(raw).trim().toUpperCase();
      if (/^[A-Z0-9]{8}$/.test(code)) {
        window.localStorage.setItem(REF_STORAGE_KEY, code);
      }
      url.searchParams.delete("ref");
      window.history.replaceState(null, "", url.pathname + url.search + url.hash);
    } catch (e) {
      /* ignore */
    }
  }
  function getPendingReferralCode() {
    try { return window.localStorage.getItem(REF_STORAGE_KEY) || ""; } catch (e) { return ""; }
  }
  function clearPendingReferralCode() {
    try { window.localStorage.removeItem(REF_STORAGE_KEY); } catch (e) { /* ignore */ }
  }

  let referralClaimInFlight = null;
  let referralClaimedFor = ""; // 이 페이지에서 이미 claim 결과를 받은 회원 id

  async function claimReferral(code) {
    const c = String(code || "").trim().toUpperCase();
    if (!/^[A-Z0-9]{8}$/.test(c)) return { status: "invalid_code", recorded: false, rewarded: false, reward: 0 };
    const user = requireUser();
    if (!user) return { status: "not_signed_in", recorded: false, rewarded: false, reward: 0 };
    try {
      const { data, error } = await client.rpc("claim_referral", { p_code: c });
      if (error) {
        console.warn("[EveryParrot] claim_referral failed:", error.message || error);
        return { status: "error", message: friendlyError(error) };
      }
      const d = (data && typeof data === "object") ? data : {};
      return {
        status: d.status || "invalid_code",
        recorded: !!d.recorded,
        rewarded: !!d.rewarded,
        reward: Number(d.reward) || 0,
      };
    } catch (e) {
      console.warn("[EveryParrot] claim_referral error", e);
      return { status: "error", message: friendlyError(e) };
    }
  }

  async function claimPendingReferral() {
    const user = requireUser();
    if (!user) return { status: "not_signed_in" };
    const code = getPendingReferralCode();
    if (!code) return { status: "none" };
    if (referralClaimedFor === user.id) return { status: "none" };
    if (referralClaimInFlight) return referralClaimInFlight;
    referralClaimInFlight = (async () => {
      try {
        const result = await claimReferral(code);
        if (result && result.status === "error") {
          // 네트워크/일시 오류 → 보관한 코드를 남겨 두고 다음 로그인·새로고침 때 다시 시도
          return result;
        }
        clearPendingReferralCode();
        referralClaimedFor = user.id;
        try {
          if (window.EP_APP && typeof window.EP_APP.onReferralClaimed === "function") window.EP_APP.onReferralClaimed(result);
        } catch (e2) {
          console.warn("[EveryParrot] EP_APP.onReferralClaimed failed", e2);
        }
        return result;
      } finally {
        referralClaimInFlight = null;
      }
    })();
    return referralClaimInFlight;
  }

  async function loadMyReferral() {
    const user = requireUser();
    if (!user || !state.live) {
      state.referral = null;
      return null;
    }
    try {
      const { data, error } = await client.rpc("get_or_create_my_referral");
      if (error) {
        console.warn("[EveryParrot] get_or_create_my_referral failed:", error.message || error);
        state.referral = null;
        return null;
      }
      if (data && typeof data === "object" && data.code) {
        state.referral = {
          uid: user.id,
          code: String(data.code),
          total_signups: Number(data.total_signups) || 0,
          today_signups: Number(data.today_signups) || 0,
          total_passports: Number(data.total_passports) || 0,
          total_points_earned: Number(data.total_points_earned) || 0,
          daily_cap: REF_DAILY_CAP,
        };
        return state.referral;
      }
      state.referral = null;
      return null;
    } catch (e) {
      console.warn("[EveryParrot] get_or_create_my_referral error", e);
      state.referral = null;
      return null;
    }
  }

  async function syncReferral() {
    const user = requireUser();
    if (!user) {
      state.referral = null;
      return;
    }
    if (state.referral && state.referral.uid && state.referral.uid !== user.id) state.referral = null;
    if (state.live) await claimPendingReferral();
    await loadMyReferral();
  }

  /* ---------- auth actions ---------- */
  function redirectUrl() {
    return window.location.origin + window.location.pathname;
  }

  function signInWithGoogle() {
    return client.auth.signInWithOAuth({ provider: "google", options: { redirectTo: redirectUrl() } });
  }
  function signInWithKakao() {
    return client.auth.signInWithOAuth({ provider: "kakao", options: { redirectTo: redirectUrl() } });
  }
  async function signOut() {
    try {
      await client.auth.signOut();
    } catch (e) {
      console.warn("[EveryParrot] signOut failed", e);
    }
    await setSession(null);
    state.referral = null;
    referralClaimedFor = "";
    notifyApp();
  }

  window.EP_SUPABASE = {
    available: true,
    url: SUPABASE_URL,
    adminEmail: ADMIN_EMAIL,
    client,
    state,
    getSession: async () => {
      const { data } = await client.auth.getSession();
      return data ? data.session : null;
    },
    signInWithGoogle,
    signInWithKakao,
    signOut,
    ping: async () => {
      const { error } = await client.from("passports").select("id", { head: true, count: "exact" });
      return !error;
    },
    refreshProviders,
    refreshAll,
    uploadParrotImage,
    createPassport,
    setPassportStatus,
    deletePassport,
    createPhoto,
    setPhotoStatus,
    deletePhoto,
    createBoardPost,
    deleteBoardPost,
    createComment,
    deleteComment,
    setLike,
    createCollabRequest,
    setCollabRequestStatus,
    addAdmin,
    removeAdmin,
    countMyToday,
    getMyReferral: loadMyReferral,
    refreshReferral: async () => {
      await loadMyReferral();
      notifyApp();
      return state.referral;
    },
    claimReferral,
    friendlyError,
  };

  /* ---------- login button wiring ---------- */
  function bindLoginButtons() {
    const g = document.getElementById("loginRealGoogleBtn");
    if (g && !g.dataset.epBound) {
      g.dataset.epBound = "1";
      g.addEventListener("click", async () => {
        if (g.disabled) return;
        const original = g.innerHTML;
        g.disabled = true;
        g.textContent = L("Google 로그인 이동 중...", "Redirecting to Google…");
        try {
          const { error } = await signInWithGoogle();
          if (error) {
            g.disabled = false;
            g.innerHTML = original;
            alert(L("구글 로그인 중 문제가 생겼어요: ", "There was a problem signing in with Google: ") + error.message);
          }
        } catch (e) {
          g.disabled = false;
          g.innerHTML = original;
          alert(L("구글 로그인 중 문제가 생겼어요: ", "There was a problem signing in with Google: ") + ((e && e.message) || e));
        }
      });
    }
    const k = document.getElementById("loginRealKakaoBtn");
    if (k && !k.dataset.epBound) {
      k.dataset.epBound = "1";
      k.addEventListener("click", async () => {
        if (k.disabled) return;
        const original = k.innerHTML;
        k.disabled = true;
        k.textContent = L("카카오 로그인 이동 중...", "Redirecting to Kakao…");
        try {
          const { error } = await signInWithKakao();
          if (error) {
            k.disabled = false;
            k.innerHTML = original;
            alert(L("카카오 로그인 중 문제가 생겼어요: ", "There was a problem signing in with Kakao: ") + error.message);
          }
        } catch (e) {
          k.disabled = false;
          k.innerHTML = original;
          alert(L("카카오 로그인 중 문제가 생겼어요: ", "There was a problem signing in with Kakao: ") + ((e && e.message) || e));
        }
      });
    }
  }

  /* ---------- init ---------- */
  let authChangeTimer = null;
  async function handleAuthChange(session) {
    await setSession(session);
    cleanAuthUrl();
    if (state.live) await loadAll();
    await syncReferral();
    notifyApp();
  }

  client.auth.onAuthStateChange((event, session) => {
    if (event === "INITIAL_SESSION" || event === "TOKEN_REFRESHED") return;
    if (authChangeTimer) clearTimeout(authChangeTimer);
    authChangeTimer = setTimeout(() => {
      authChangeTimer = null;
      handleAuthChange(session).catch((e) => console.warn("[EveryParrot] auth change failed", e));
    }, 0);
  });

  async function init() {
    captureReferralFromUrl();
    try {
      await client.auth.getSession();
    } catch (e) {
      console.warn("[EveryParrot] getSession failed", e);
    }
    cleanAuthUrl();
    try {
      const { error } = await client.from("passports").select("id", { head: true, count: "exact" });
      state.live = !error;
      if (error) console.warn("[EveryParrot] Data API ping failed:", error.message || error);
    } catch (e) {
      state.live = false;
      console.warn("[EveryParrot] Data API ping error", e);
    }
    try {
      await refreshProviders();
    } catch (e) {
      /* ignore */
    }
    await refreshAll();
  }

  function start() {
    bindLoginButtons();
    init().catch((e) => console.warn("[EveryParrot] init failed", e));
  }
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", start);
  } else {
    start();
  }
})();
