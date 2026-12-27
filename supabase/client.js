/* EveryParrot - Live Supabase Client (public/publishable key only, protected by RLS) */
(function () {
  const SUPABASE_URL = "https://kwcxpgykzfjeqhhtywhu.supabase.co";
  const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_DO0TWqe3fKdCiWq70H16pw_t7pVRwHW";
  const ADMIN_EMAIL = "leenamil@gmail.com";

  if (!window.supabase || typeof window.supabase.createClient !== "function") {
    console.warn("[EveryParrot] Supabase SDK failed to load.");
    return;
  }

  const client = window.supabase.createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true,
    },
  });

  window.EP_SUPABASE = {
    url: SUPABASE_URL,
    adminEmail: ADMIN_EMAIL,
    client,
    async getSession() {
      const { data } = await client.auth.getSession();
      return data ? data.session : null;
    },
    async signInWithGoogle() {
      return client.auth.signInWithOAuth({
        provider: "google",
        options: { redirectTo: window.location.origin + window.location.pathname },
      });
    },
    async signInWithKakao() {
      return client.auth.signInWithOAuth({
        provider: "kakao",
        options: { redirectTo: window.location.origin + window.location.pathname },
      });
    },
    async signOut() {
      return client.auth.signOut();
    },
    async ping() {
      const { error } = await client.from("passports").select("id", { head: true, count: "exact" });
      return !error;
    },
    async uploadParrotImage(file) {
      const session = await this.getSession();
      if (!session || !session.user) throw new Error("로그인이 필요해요.");
      const safeExt = (file.name || "photo.jpg").split(".").pop().toLowerCase().replace(/[^a-z0-9]/g, "") || "jpg";
      const path = `${session.user.id}/${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${safeExt}`;
      const { error } = await client.storage.from("parrot-media").upload(path, file, {
        cacheControl: "3600",
        upsert: false,
      });
      if (error) throw error;
      const { data } = client.storage.from("parrot-media").getPublicUrl(path);
      return data.publicUrl;
    },
  };

  function applyRealSession(session) {
    const pill = document.getElementById("authRolePill");
    const emailText = document.getElementById("authEmailText");
    const actions = document.getElementById("authActions");
    const adminTab = document.getElementById("tab-admin");
    const mainTabs = document.getElementById("mainTabs");
    if (!session || !session.user) return;
    const email = (session.user.email || "").toLowerCase();
    const isAdmin = email === ADMIN_EMAIL;
    if (pill) {
      pill.className = "role-pill " + (isAdmin ? "admin" : "user");
      pill.textContent = isAdmin ? "관리자" : "회원";
    }
    if (emailText) emailText.textContent = session.user.email || "";
    if (adminTab) adminTab.hidden = !isAdmin;
    if (mainTabs) mainTabs.classList.toggle("has-admin", isAdmin);
    if (actions) {
      actions.innerHTML = '<button class="share-btn" type="button" id="realLogoutBtn">로그아웃</button>';
      const logoutBtn = document.getElementById("realLogoutBtn");
      if (logoutBtn) {
        logoutBtn.addEventListener("click", async () => {
          await client.auth.signOut();
          window.location.reload();
        });
      }
    }
  }

  document.addEventListener("DOMContentLoaded", async () => {
    const realGoogleBtn = document.getElementById("loginRealGoogleBtn");
    if (realGoogleBtn) {
      realGoogleBtn.addEventListener("click", async () => {
        realGoogleBtn.disabled = true;
        realGoogleBtn.textContent = "Google 로그인 이동 중...";
        const { error } = await window.EP_SUPABASE.signInWithGoogle();
        if (error) {
          realGoogleBtn.disabled = false;
          realGoogleBtn.textContent = "실제 Google 계정으로 로그인";
          alert("구글 로그인 중 문제가 생겼어요: " + error.message);
        }
      });
    }
    const session = await window.EP_SUPABASE.getSession();
    if (session) applyRealSession(session);
    client.auth.onAuthStateChange((_event, nextSession) => {
      if (nextSession) applyRealSession(nextSession);
    });
  });
})();
