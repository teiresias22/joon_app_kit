// OAuth 승인 페이지(사람이 보는 화면) — 앱 함수가 만든 승인 요청(사용자 코드)을 보여 주고, 앱에서 승인되면
// 2초 폴링으로 알아채 AI의 redirect_uri로 돌려보낸다. 설계: "AI 커넥터 설계 — MCP + OAuth (v2)" 앱 승인 흐름.
// 클라이언트 이름은 AI(누구나 등록 가능)가 정한 값이라 반드시 이스케이프한다.

export type Lang = "ko" | "en" | "es" | "ja";

type Text = {
  title: (app: string) => string;
  lead: (client: string, app: string) => string;
  codeLabel: string;
  steps: (app: string) => string[];
  scopes: string;
  read: string;
  write: string;
  waiting: string;
  approved: string;
  denied: string;
  expired: string;
  notMine: string;
  errorTitle: string;
};

const T: Record<Lang, Text> = {
  ko: {
    title: (a) => `${a} 연결 승인`,
    lead: (c, a) => `${c}에서 내 ${a} 기록에 접근하려고 해요. 휴대폰의 ${a} 앱에서 아래 코드를 입력해 승인하세요.`,
    codeLabel: "승인 코드",
    steps: (a) => [`휴대폰에서 ${a} 앱을 열어요`, "설정 → AI 연결 → 연결 승인을 눌러요", "이 코드를 입력하고 승인해요"],
    scopes: "요청한 권한",
    read: "읽기",
    write: "쓰기",
    waiting: "앱에서 승인하기를 기다리는 중… 승인하면 이 창이 자동으로 돌아가요. 코드는 10분 동안 유효해요.",
    approved: "승인됐어요. 돌아가는 중…",
    denied: "연결을 거절했어요. 돌아가는 중…",
    expired: "코드가 만료됐어요. AI에서 연결을 다시 시작해 주세요.",
    notMine: "직접 시작한 연결이 아니라면 코드를 입력하지 말고 이 창을 닫으세요.",
    errorTitle: "연결 요청이 올바르지 않아요",
  },
  en: {
    title: (a) => `Approve ${a} connection`,
    lead: (c, a) => `${c} wants to access your ${a} records. Enter the code below in the ${a} app on your phone to approve.`,
    codeLabel: "Approval code",
    steps: (a) => [`Open the ${a} app on your phone`, "Go to Settings → AI connection → Approve connection", "Enter this code and approve"],
    scopes: "Requested access",
    read: "read",
    write: "write",
    waiting: "Waiting for approval in the app… This window continues on its own once you approve. The code is valid for 10 minutes.",
    approved: "Approved. Returning…",
    denied: "You declined the connection. Returning…",
    expired: "The code has expired. Start connecting again from your AI.",
    notMine: "If you didn't start this connection yourself, don't enter the code — just close this window.",
    errorTitle: "This connection request isn't valid",
  },
  es: {
    title: (a) => `Aprobar la conexión con ${a}`,
    lead: (c, a) => `${c} quiere acceder a tus registros de ${a}. Introduce el código de abajo en la app ${a} de tu móvil para aprobarlo.`,
    codeLabel: "Código de aprobación",
    steps: (a) => [`Abre la app ${a} en tu móvil`, "Ve a Ajustes → Conexión con IA → Aprobar conexión", "Introduce este código y apruébalo"],
    scopes: "Acceso solicitado",
    read: "lectura",
    write: "escritura",
    waiting: "Esperando la aprobación en la app… Esta ventana seguirá sola cuando apruebes. El código vale 10 minutos.",
    approved: "Aprobado. Volviendo…",
    denied: "Has rechazado la conexión. Volviendo…",
    expired: "El código ha caducado. Vuelve a iniciar la conexión desde tu IA.",
    notMine: "Si no iniciaste tú esta conexión, no introduzcas el código y cierra esta ventana.",
    errorTitle: "Esta solicitud de conexión no es válida",
  },
  ja: {
    title: (a) => `${a} への接続を承認`,
    lead: (c, a) => `${c} が ${a} の記録にアクセスしようとしています。スマートフォンの ${a} アプリで下のコードを入力して承認してください。`,
    codeLabel: "承認コード",
    steps: (a) => [`スマートフォンで ${a} アプリを開く`, "設定 → AI連携 → 接続を承認 をタップ", "このコードを入力して承認する"],
    scopes: "要求された権限",
    read: "読み取り",
    write: "書き込み",
    waiting: "アプリでの承認を待っています… 承認するとこの画面は自動で戻ります。コードの有効期限は10分です。",
    approved: "承認されました。戻っています…",
    denied: "接続を拒否しました。戻っています…",
    expired: "コードの有効期限が切れました。AI から接続をやり直してください。",
    notMine: "自分で始めた接続でなければ、コードを入力せずにこの画面を閉じてください。",
    errorTitle: "この接続リクエストは無効です",
  },
};

export function pickLang(acceptLanguage: string | null): Lang {
  for (const part of (acceptLanguage ?? "").split(",")) {
    const l = part.trim().slice(0, 2).toLowerCase();
    if (l === "ko" || l === "en" || l === "es" || l === "ja") return l;
  }
  return "en";
}

export const esc = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

const STYLE = `
:root{color-scheme:light dark;--ink:#1d1d1f;--quiet:#6e6e73;--line:#e5e5ea;--bg:#fff;--box:#f5f5f7;--accent:#3b6fd8}
@media (prefers-color-scheme:dark){:root{--ink:#f5f5f7;--quiet:#a1a1a6;--line:#38383a;--bg:#111;--box:#1c1c1e;--accent:#7fa6ff}}
body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI","Apple SD Gothic Neo","Hiragino Sans",sans-serif}
main{max-width:520px;margin:0 auto;padding:40px 20px 56px}
h1{font-size:24px;margin:0 0 8px}.lead{color:var(--quiet);margin:0 0 24px}
.code{background:var(--box);border-radius:14px;padding:20px;text-align:center;margin:0 0 20px}
.code small{display:block;color:var(--quiet);font-size:13px;margin-bottom:6px}
.code b{font:700 38px/1.2 ui-monospace,SFMono-Regular,Menlo,monospace;letter-spacing:.08em;user-select:all}
ol{padding-left:22px;margin:0 0 16px}.meta{color:var(--quiet);font-size:14px;margin:0 0 4px}
#status{margin:20px 0 0;padding:12px 14px;border-radius:10px;background:var(--box);font-size:15px}
.warn{margin-top:24px;color:var(--quiet);font-size:14px;border-top:1px solid var(--line);padding-top:16px}`;

const page = (lang: Lang, title: string, body: string, nonce?: string, script?: string) =>
  `<!doctype html><html lang="${lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">` +
  `<meta name="referrer" content="no-referrer"><link rel="icon" href="/favicon.ico" sizes="48x48"><link rel="icon" href="/favicon.svg" type="image/svg+xml"><link rel="apple-touch-icon" href="/apple-touch-icon.png"><title>${esc(title)}</title><style>${STYLE}</style></head><body><main>${body}</main>` +
  (script ? `<script nonce="${nonce}">${script}</script>` : "") + `</body></html>`;

export type PendingRequest = {
  request_id: string;
  user_code: string;
  poll_secret: string;
  client_name: string;
  redirect_host: string;
  scopes: string[];
};

/** 승인 대기 페이지. pollUrl = 같은 출처의 /<앱>/oauth/poll. */
export function authorizePage(lang: Lang, appTitle: string, r: PendingRequest, pollUrl: string, nonce: string): string {
  const t = T[lang];
  const client = esc(r.client_name);
  const app = esc(appTitle);
  const scopes = r.scopes.map((s) => (s === "write" ? t.write : t.read)).join(" · ");
  const data = JSON.stringify({ id: r.request_id, secret: r.poll_secret, url: pollUrl, approved: t.approved, denied: t.denied, expired: t.expired })
    .replace(/</g, "\\u003c");
  const body = `<h1>${esc(t.title(appTitle))}</h1>
<p class="lead">${t.lead(`<b>${client}</b>`, app)}</p>
<div class="code"><small>${esc(t.codeLabel)}</small><b>${esc(r.user_code)}</b></div>
<ol>${t.steps(appTitle).map((s) => `<li>${esc(s)}</li>`).join("")}</ol>
<p class="meta">${esc(t.scopes)}: ${esc(scopes)}</p>
<p class="meta">→ ${esc(r.redirect_host)}</p>
<p id="status" role="status">${esc(t.waiting)}</p>
<p class="warn">${esc(t.notMine)}</p>`;
  const script = `const d=${data};const s=document.getElementById("status");let stop=false;
async function tick(){if(stop)return;try{const r=await fetch(d.url,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({request_id:d.id,poll_secret:d.secret})});
const j=await r.json();if(j.redirect){stop=true;s.textContent=j.status==="approved"?d.approved:d.denied;location.replace(j.redirect);return}
if(j.status==="expired"||j.status==="not_found"||j.status==="done"){stop=true;s.textContent=d.expired;return}}catch(e){}
setTimeout(tick,2000)}setTimeout(tick,2000);`;
  return page(lang, t.title(appTitle), body, nonce, script);
}

export function errorPage(lang: Lang, appTitle: string, description: string): string {
  const t = T[lang];
  return page(lang, t.errorTitle, `<h1>${esc(t.errorTitle)}</h1><p class="lead">${esc(appTitle)} · ${esc(description)}</p>`);
}
