// AI 게이트웨이 라우팅 — ai.joon.is-a.dev/<앱>/<경로> → 앱별 agent-api 함수.
// 설계: "AI 커넥터 설계 — MCP + OAuth (v2)" 전체 구조. 상태 없음 — 키·토큰 확인과 데이터는 전부 앱 함수가 한다.
// 2단계(OAuth)에서 /.well-known/* 와 /<앱>/oauth/* 를 여기에 더한다.

export const BACKENDS: Record<string, string> = {
  colorofdays: "https://uvonbpeniprufdpmbhse.supabase.co/functions/v1/agent-api",
  "time-with-me": "https://piwlnsqjnwpecinqelkz.supabase.co/functions/v1/agent-api",
  almost: "https://br-green-star-b324gsmm-agentapi.compute.c-4.ap-southeast-1.aws.neon.tech",
  discard: "https://br-small-waterfall-b3eh932y-agentapi.compute.c-4.ap-southeast-1.aws.neon.tech",
};

/** 1단계에서 여는 경로: MCP와 v1 REST. */
const ALLOWED = /^\/(mcp|v1(\/[^]*)?)$/;

/** 앱 함수로 넘기는 요청 헤더(나머지 — 쿠키·CF 헤더 등 — 는 버린다). */
const FORWARD_REQ = ["authorization", "content-type", "accept", "mcp-protocol-version", "idempotency-key", "user-agent"];
/** 돌려주는 응답 헤더. */
const FORWARD_RES = ["content-type", "www-authenticate", "retry-after", "allow", "idempotent-replay"];

export function target(url: URL): string | null {
  const m = url.pathname.match(/^\/([a-z-]+)(\/.*)$/);
  if (!m) return null;
  const base = BACKENDS[m[1]];
  const rest = m[2].replace(/\/$/, "");
  if (!base || !ALLOWED.test(rest)) return null;
  return `${base}${rest}${url.search}`;
}

const INDEX = `AI connector gateway for Color of Days, Time with Me, Almost and Discard.
Add https://ai.joon.is-a.dev/<app>/mcp as a custom connector in your AI app.
Apps: ${Object.keys(BACKENDS).join(", ")}
`;

export async function handle(req: Request, fetcher: typeof fetch = fetch): Promise<Response> {
  const url = new URL(req.url);
  if (url.pathname === "/" && req.method === "GET") {
    return new Response(INDEX, { headers: { "Content-Type": "text/plain; charset=utf-8" } });
  }
  const to = target(url);
  if (!to) return Response.json({ error: "not_found" }, { status: 404 });

  const headers = new Headers();
  for (const h of FORWARD_REQ) {
    const v = req.headers.get(h);
    if (v) headers.set(h, v);
  }
  const hasBody = req.method !== "GET" && req.method !== "HEAD";
  let res: Response;
  try {
    res = await fetcher(to, {
      method: req.method,
      headers,
      body: hasBody ? await req.arrayBuffer() : undefined,
      redirect: "manual",
    });
  } catch {
    return Response.json({ error: "upstream_unavailable" }, { status: 502 });
  }
  const out = new Headers({ "Cache-Control": "no-store" });
  for (const h of FORWARD_RES) {
    const v = res.headers.get(h);
    if (v) out.set(h, v);
  }
  return new Response(res.body, { status: res.status, headers: out });
}
