// Cloudflare Pages Functions 진입점 — 모든 경로를 src/routes.ts의 handle로.
import { handle } from "../src/routes.ts";

export const onRequest = (ctx: { request: Request }) => handle(ctx.request);
