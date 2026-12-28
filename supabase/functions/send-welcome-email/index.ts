// EveryParrot — 새 가입 환영 메일 자동 발송 Edge Function
//
// 흐름: auth.users INSERT 트리거(public.send_welcome_email_on_signup)
//       → pg_net http_post → 이 함수 → Resend API → 가입자 이메일
//
// 환경 변수(Edge Function Secrets)
//   - RESEND_API_KEY          : Resend 발신 전용 API 키 (everyparrot.com, Sending access)
//   - WELCOME_WEBHOOK_SECRET  : DB 트리거 ↔ 이 함수 사이 공유 비밀 (x-welcome-secret 헤더)
//
// - 인증: x-welcome-secret 헤더가 WELCOME_WEBHOOK_SECRET 과 일치해야만 동작 (verify_jwt = false)
// - 이메일이 없는 회원(예: 카카오 이메일 미동의)은 건너뛴다 (ok:true, skipped:"no_email")
// - 템플릿: angster-web/email-templates/welcome.html 최신 내용을 그대로 내장 (TEMPLATE 상수)

const FROM = "EveryParrot <hello@everyparrot.com>";
const REPLY_TO = "everyparrotcom@gmail.com";
const SUBJECT = "[EveryParrot] 정말 반갑고, 가입해 주셔서 진심으로 감사합니다! 🌻 Welcome to EveryParrot!";

// email-templates/welcome.html 과 동일한 HTML (그대로 내장)
const TEMPLATE: string = "<!doctype html>\n<html lang=\"ko\">\n<head>\n  <meta charset=\"utf-8\" />\n  <meta name=\"viewport\" content=\"width=device-width,initial-scale=1\" />\n  <title>정말 반갑고, 가입해 주셔서 진심으로 감사합니다! 🌻</title>\n</head>\n<body style=\"margin:0;padding:0;background:#FDF4E7;font-family:-apple-system,BlinkMacSystemFont,'Apple SD Gothic Neo','Malgun Gothic',Arial,sans-serif;color:#3A2618;\">\n  <table role=\"presentation\" width=\"100%\" cellpadding=\"0\" cellspacing=\"0\" style=\"background:#FDF4E7;padding:30px 14px;\">\n    <tr>\n      <td align=\"center\">\n        <!-- Card Shell -->\n        <table role=\"presentation\" width=\"100%\" cellpadding=\"0\" cellspacing=\"0\" style=\"max-width:560px;background:#FFFBF5;border-radius:28px;overflow:hidden;border:2px solid #F3DEC5;box-shadow:0 10px 30px rgba(154,78,24,0.10);\">\n\n          <!-- Top Greeting Ribbon -->\n          <tr>\n            <td align=\"center\" style=\"background:linear-gradient(135deg,#EA580C 0%,#F59E0B 100%);padding:18px 24px 16px;color:#FFFFFF;\">\n              <div style=\"font-size:12px;font-weight:700;letter-spacing:1.2px;opacity:0.92;text-transform:uppercase;\">EveryParrot · Welcome Card</div>\n              <div style=\"font-size:25px;font-weight:900;margin-top:6px;letter-spacing:-0.4px;\">와아! 우리 놀이터에 오신 걸<br />진심으로 환영해요! 🎉</div>\n            </td>\n          </tr>\n\n          <!-- Watercolor Bouquet Illustration -->\n          <tr>\n            <td align=\"center\" style=\"padding:22px 24px 6px;background:#FFFBF5;\">\n              <img src=\"https://everyparrot.com/images/welcome-email-art.jpg\" alt=\"EveryParrot 앵무새 친구들의 환영 꽃다발\" width=\"320\" style=\"display:block;width:100%;max-width:320px;height:auto;border-radius:20px;\" />\n            </td>\n          </tr>\n\n          <!-- Sincere & Playful Letter (KO) -->\n          <tr>\n            <td align=\"center\" style=\"padding:8px 30px 12px;\">\n              <div style=\"font-size:18px;font-weight:800;color:#D9480F;line-height:1.5;\">\n                정말 반갑고, 가입해 주셔서 진심으로 감사합니다! 🌻\n              </div>\n              <p style=\"margin:16px 0 0;font-size:14.5px;line-height:1.85;color:#4E3828;\">\n                세상에 이렇게 반가운 발자국이 하나 더 찍혔네요! 🐾<br />\n                수많은 사이트 중에 우리 <strong>everyparrot.com</strong>을 찾아와 주시고<br />\n                직접 가입까지 해 주셔서 정말 마음 깊이 감사드려요.\n              </p>\n              <p style=\"margin:12px 0 0;font-size:14.5px;line-height:1.85;color:#4E3828;\">\n                이곳은 집사님과 앵무새가 함께 웃고 수다 떠는<br />\n                <strong>전 세계 앵무새 친구들의 작은 놀이터</strong>예요.<br />\n                우리 집 아이 깃털 자랑부터 귀여운 하루 기록까지,<br />\n                부담 없이 편하게 놀다 가세요!\n              </p>\n            </td>\n          </tr>\n\n          <!-- Warm 3-Step Card -->\n          <tr>\n            <td style=\"padding:12px 28px 6px;\">\n              <table role=\"presentation\" width=\"100%\" cellpadding=\"0\" cellspacing=\"0\" style=\"background:#FFF3E2;border-radius:18px;border:1.5px dashed #F0C69A;\">\n                <tr>\n                  <td style=\"padding:18px 20px;font-size:13.8px;line-height:1.9;color:#442E1F;\">\n                    <div style=\"font-weight:800;color:#C2410C;margin-bottom:6px;text-align:center;\">🐣 오늘 꼭 한 번 해 보시면 재밌어요!</div>\n                    <div><strong>① 🛂 앵무새 패스포트 만들어 주세요</strong><br /><span style=\"color:#6D523E;font-size:12.8px;\">사진 한 장이면 1분 완성! (초창기 멤버 <strong>1세대 파운더</strong> 배지 증정 중!)</span></div>\n                    <div style=\"margin-top:8px;\"><strong>② 🎬 AI 영상 친구 신청해 보세요</strong><br /><span style=\"color:#6D523E;font-size:12.8px;\">다른 친구 앵무새와 나란히 수다 떠는 8초 AI 영상을 선물해 드려요!</span></div>\n                    <div style=\"margin-top:8px;\"><strong>③ 🌻 돌보기 · 쓰다듬기 게임 해 보세요</strong><br /><span style=\"color:#6D523E;font-size:12.8px;\">밥 주고, 샤워시키고, 뽀뽀까지! 하루 5분 즐겁게 앵무새와 놀아 보세요!</span></div>\n                  </td>\n                </tr>\n              </table>\n            </td>\n          </tr>\n\n          <!-- Buttons -->\n          <tr>\n            <td align=\"center\" style=\"padding:22px 28px 18px;\">\n              <a href=\"https://everyparrot.com/?tab=passport\" style=\"display:inline-block;background:linear-gradient(135deg,#EA580C 0%,#F97316 100%);color:#FFFFFF;text-decoration:none;font-size:15.5px;font-weight:800;padding:14px 32px;border-radius:999px;box-shadow:0 4px 14px rgba(234,88,12,0.28);\">\n                첫 패스포트 만들러 가기 →\n              </a>\n              <div style=\"margin-top:12px;font-size:13px;\">\n                <a href=\"https://everyparrot.com/?tab=games&amp;game=care\" style=\"color:#C2410C;text-decoration:underline;font-weight:700;\">게임 해 보기</a>\n                <span style=\"color:#D8BFA8;margin:0 9px;\">·</span>\n                <a href=\"https://everyparrot.com/#collab\" style=\"color:#C2410C;text-decoration:underline;font-weight:700;\">AI 영상 친구 구경하기</a>\n              </div>\n            </td>\n          </tr>\n\n          <!-- Divider -->\n          <tr>\n            <td style=\"padding:0 30px;\">\n              <div style=\"border-top:1px dashed #EBD2B8;\"></div>\n            </td>\n          </tr>\n\n          <!-- English Greeting Card Section -->\n          <tr>\n            <td align=\"center\" style=\"padding:18px 30px 22px;\">\n              <div style=\"font-size:14.5px;font-weight:800;color:#B45309;\">Welcome to the Flock! Thank you from the bottom of our hearts 🌍💛</div>\n              <p style=\"margin:8px 0 0;font-size:12.8px;line-height:1.7;color:#6E5340;\">\n                Our little flock brought sunflower seeds and a party hat just for you!<br />\n                Create a free global passport for your parrot in 1 minute, make 8-second AI Video Friends, and enjoy daily care mini-games with parrot lovers around the world.\n              </p>\n              <a href=\"https://everyparrot.com/?lang=en&amp;tab=passport\" style=\"display:inline-block;margin-top:10px;color:#EA580C;font-size:12.8px;font-weight:800;text-decoration:none;\">Open in English →</a>\n            </td>\n          </tr>\n\n          <!-- Signature Footer -->\n          <tr>\n            <td align=\"center\" style=\"background:#F8EBDC;padding:18px 24px;font-size:12.5px;line-height:1.75;color:#7A5E49;\">\n              언제나 깃털처럼 보송보송하고 행복한 애조생활 되세요! 🧡<br />\n              <strong>EveryParrot · 전 세계 앵무새 친구들의 놀이터 드림</strong><br />\n              <span style=\"font-size:11.5px;color:#9B7E68;\">\n                <a href=\"https://everyparrot.com/\" style=\"color:#EA580C;text-decoration:none;font-weight:600;\">https://everyparrot.com/</a>\n                ·\n                <a href=\"https://everyparrot.com/privacy.html\" style=\"color:#9B7E68;text-decoration:underline;\">개인정보처리방침</a>\n              </span>\n            </td>\n          </tr>\n\n        </table>\n      </td>\n    </tr>\n  </table>\n</body>\n</html>\n";

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });
}

function timingSafeEqual(a: string, b: string): boolean {
  const ea = new TextEncoder().encode(a);
  const eb = new TextEncoder().encode(b);
  if (ea.length === 0 || ea.length !== eb.length) return false;
  let diff = 0;
  for (let i = 0; i < ea.length; i++) diff |= ea[i] ^ eb[i];
  return diff === 0;
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== "POST") return json({ ok: false, error: "method_not_allowed" }, 405);

  const expected = Deno.env.get("WELCOME_WEBHOOK_SECRET") ?? "";
  const got = req.headers.get("x-welcome-secret") ?? "";
  if (!expected || !timingSafeEqual(expected, got)) {
    return json({ ok: false, error: "unauthorized" }, 401);
  }

  let payload: Record<string, unknown> = {};
  try {
    payload = await req.json();
  } catch {
    return json({ ok: false, error: "invalid_json" }, 400);
  }

  // DB 트리거는 { type, schema, table, record: { email, ... } } 형태로 보낸다.
  // 수동 테스트는 { "email": "..." } 만 보내도 된다.
  const rec = (payload.record ?? payload) as Record<string, unknown>;
  const email = typeof rec.email === "string" ? rec.email.trim() : "";

  if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    return json({ ok: true, skipped: "no_email" });
  }

  const apiKey = Deno.env.get("RESEND_API_KEY") ?? "";
  if (!apiKey) return json({ ok: false, error: "missing_resend_api_key" }, 500);

  const res = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      "Authorization": `Bearer ${apiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: FROM,
      to: [email],
      reply_to: REPLY_TO,
      subject: SUBJECT,
      html: TEMPLATE,
    }),
  });

  const text = await res.text();
  if (!res.ok) {
    console.error("resend_error", res.status, text.slice(0, 500));
    return json({ ok: false, error: "resend_failed", status: res.status, detail: text.slice(0, 500) }, 502);
  }

  let id: string | null = null;
  try {
    id = (JSON.parse(text) as { id?: string }).id ?? null;
  } catch {
    // ignore parse error
  }
  return json({ ok: true, id });
});
