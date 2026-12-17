import {
    appleSignIn,
    deleteAccount,
    getMcpToken,
    HttpError,
    login,
    logout,
    me,
    readBody,
    register,
    rotateMcpToken,
} from "./accounts";
import {AppleKeyCache} from "./apple";
import type {AppleFetch, AppleKeyConfig} from "./appleRevoke";
import {authenticate, type Principal, type TokenKind} from "./auth";
import {handleMcp} from "./mcp";
import {pull, push} from "./sync";
import type {ChangeSet} from "./schema";

export interface Env {
    DB: D1Database;
    /** Legacy single-user secret. When set, it authenticates as the oldest account. */
    API_TOKEN?: string;
    TIMEZONE: string;
    /** Per-IP limit on sign-in endpoints (Workers rate-limit binding). Optional so tests can omit it. */
    AUTH_LIMITER?: RateLimit;
    /** Sign in with Apple key, used to revoke Apple sign-in when an account is deleted. */
    APPLE_TEAM_ID?: string;
    APPLE_KEY_ID?: string;
    APPLE_PRIVATE_KEY?: string;
}

function appleKeyConfig(env: Env): AppleKeyConfig | null {
    if (!env.APPLE_TEAM_ID || !env.APPLE_KEY_ID || !env.APPLE_PRIVATE_KEY) return null;
    return {teamId: env.APPLE_TEAM_ID, keyId: env.APPLE_KEY_ID, privateKey: env.APPLE_PRIVATE_KEY};
}

const SIGN_IN_PATHS = new Set(["/api/auth/register", "/api/auth/login", "/api/auth/apple"]);

/** A body is optional on DELETE /api/account (only Apple accounts send one). */
async function optionalBody(request: Request): Promise<Record<string, unknown>> {
    if (!request.headers.get("Content-Length") && !request.body) return {};
    const text = await request.text();
    if (!text.trim()) return {};
    try {
        const body = JSON.parse(text);
        return body && typeof body === "object" && !Array.isArray(body) ? body : {};
    } catch {
        throw new HttpError(400, "Invalid JSON body");
    }
}

export interface AppDeps {
    appleKeys?: AppleKeyCache;
    /** Replaces fetch for Apple's token and revoke endpoints (tests). */
    appleFetch?: AppleFetch;
}

function bearer(request: Request): string | null {
    const header = request.headers.get("Authorization");
    return header?.startsWith("Bearer ") ? header.slice(7).trim() : null;
}

const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {status, headers: {"Content-Type": "application/json"}});

const LANDING = `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Beock</title><style>body{font:16px/1.5 -apple-system,system-ui,sans-serif;max-width:40rem;margin:4rem auto;padding:0 1rem;color:#1d1d1f}</style>
<p>Beock sync and MCP server.</p></html>`;

export function createApp(deps: AppDeps = {}) {
    const appleKeys = deps.appleKeys ?? new AppleKeyCache();

    async function route(request: Request, env: Env, url: URL, path: string): Promise<Response> {
        const db = env.DB;
        const method = request.method;
        const auth = async (kinds: TokenKind[] = ["session"]): Promise<Principal> => {
            const principal = await authenticate(db, bearer(request), kinds, env.API_TOKEN);
            if (!principal) throw new HttpError(401, "Not signed in");
            return principal;
        };

        if (method === "POST" && SIGN_IN_PATHS.has(path) && env.AUTH_LIMITER) {
            const ip = request.headers.get("CF-Connecting-IP") ?? "unknown";
            const {success} = await env.AUTH_LIMITER.limit({key: `auth:${ip}`});
            if (!success) throw new HttpError(429, "Too many attempts. Try again in a minute.");
        }

        if (method === "POST" && path === "/api/auth/register")
            return json(await register(db, await readBody(request)));
        if (method === "POST" && path === "/api/auth/login") return json(await login(db, await readBody(request)));
        if (method === "POST" && path === "/api/auth/apple")
            return json(await appleSignIn(db, appleKeys, await readBody(request)));
        if (method === "GET" && path === "/api/auth/me") return json(await me(db, await auth()));
        if (method === "POST" && path === "/api/auth/logout") return json(await logout(db, await auth()));
        if (method === "DELETE" && path === "/api/account")
            return json(
                await deleteAccount(db, await auth(), await optionalBody(request), {
                    config: appleKeyConfig(env),
                    fetch: deps.appleFetch,
                }),
            );
        if (method === "GET" && path === "/api/mcp-token") return json(await getMcpToken(db, await auth(), url.origin));
        if (method === "POST" && path === "/api/mcp-token/rotate")
            return json(await rotateMcpToken(db, await auth(), url.origin));

        if (method === "POST" && path === "/api/sync/push") {
            const {userId} = await auth();
            const body = (await readBody(request)) as ChangeSet;
            return json(await push(db, userId, body));
        }
        if (method === "GET" && path === "/api/sync/pull") {
            const {userId} = await auth();
            const since = Number(url.searchParams.get("since") ?? 0);
            return json(await pull(db, userId, Number.isFinite(since) ? since : 0));
        }
        return json({error: "not found"}, 404);
    }

    return {
        async fetch(request: Request, env: Env): Promise<Response> {
            const url = new URL(request.url);
            const path = url.pathname.replace(/\/+$/, "") || "/";

            if (path === "/") return new Response(LANDING, {headers: {"Content-Type": "text/html; charset=utf-8"}});
            if (path === "/healthz") return json({ok: true});

            // MCP: bearer header, or a secret path segment for clients that can't send headers.
            if (path === "/mcp" || path.startsWith("/mcp/")) {
                const pathToken = path.startsWith("/mcp/") ? decodeURIComponent(path.slice(5)) : null;
                const principal = await authenticate(
                    env.DB,
                    bearer(request) ?? pathToken,
                    ["session", "mcp"],
                    env.API_TOKEN,
                );
                if (!principal) return json({error: "unauthorized"}, 401);
                return handleMcp(request, env, principal.userId);
            }

            if (path.startsWith("/api/")) {
                try {
                    return await route(request, env, url, path);
                } catch (error) {
                    if (error instanceof HttpError) return json({error: error.message}, error.status);
                    const message = error instanceof Error ? error.message : String(error);
                    return json({error: message}, 400);
                }
            }

            return json({error: "not found"}, 404);
        },
    };
}

export default createApp() satisfies ExportedHandler<Env>;
