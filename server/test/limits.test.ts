import { describe, expect, it } from "vitest";
import { makeD1 } from "./d1-shim";
import { createApp, type Env } from "../src/index";
import { AppleKeyCache, type AppleJwk } from "../src/apple";
import { appleClientSecret } from "../src/appleRevoke";
import { MAX_FAILED_LOGINS } from "../src/accounts";

const ORIGIN = "https://beock.test";
const b64url = (bytes: ArrayBuffer | Uint8Array) =>
    Buffer.from(bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes)).toString("base64url");
const b64urlJson = (v: unknown) => b64url(new TextEncoder().encode(JSON.stringify(v)));

type FetchLog = { url: string; body: URLSearchParams }[];

function setup(
    extra: Partial<Env> = {},
    appleKeys?: AppleKeyCache,
    appleFetch?: (url: string, init: RequestInit) => Promise<Response>,
) {
    const env: Env = { DB: makeD1(), TIMEZONE: "UTC", ...extra };
    const app = createApp({ appleKeys: appleKeys ?? new AppleKeyCache(async () => []), appleFetch });
    const call = async (method: string, path: string, body?: unknown, token?: string) => {
        const headers: Record<string, string> = {
            "Content-Type": "application/json",
            "CF-Connecting-IP": "203.0.113.7",
        };
        if (token) headers.Authorization = `Bearer ${token}`;
        const res = await app.fetch(
            new Request(`${ORIGIN}${path}`, {
                method,
                headers,
                body: body === undefined ? undefined : JSON.stringify(body),
            }),
            env,
        );
        return { status: res.status, body: (await res.json()) as any };
    };
    return { env, call };
}

describe("sign-in limits", () => {
    it("locks an email after too many wrong passwords, then resets on success", async () => {
        const { env, call } = setup();
        await call("POST", "/api/auth/register", { email: "me@example.com", password: "right-password" });
        for (let i = 0; i < MAX_FAILED_LOGINS; i++) {
            expect((await call("POST", "/api/auth/login", { email: "me@example.com", password: "wrong" })).status).toBe(
                401,
            );
        }
        // Locked: even the right password is refused until the window passes.
        expect(
            (await call("POST", "/api/auth/login", { email: "ME@example.com", password: "right-password" })).status,
        ).toBe(429);

        await env.DB.prepare("UPDATE login_failures SET window_start = window_start - 3600000").run();
        expect(
            (await call("POST", "/api/auth/login", { email: "me@example.com", password: "right-password" })).status,
        ).toBe(200);
        const left = await env.DB.prepare("SELECT COUNT(*) AS n FROM login_failures").first<{ n: number }>();
        expect(left?.n).toBe(0);
    });

    it("counts unknown emails the same way", async () => {
        const { call } = setup();
        for (let i = 0; i < MAX_FAILED_LOGINS; i++)
            await call("POST", "/api/auth/login", { email: "ghost@example.com", password: "x" });
        expect((await call("POST", "/api/auth/login", { email: "ghost@example.com", password: "x" })).status).toBe(429);
    });

    it("returns 429 when the per-IP limiter says no", async () => {
        const keys: string[] = [];
        const limiter = {
            limit: async ({ key }: { key: string }) => (keys.push(key), { success: false }),
        } as unknown as RateLimit;
        const { call } = setup({ AUTH_LIMITER: limiter });
        const res = await call("POST", "/api/auth/register", { email: "a@example.com", password: "longenough" });
        expect(res.status).toBe(429);
        expect(keys).toEqual(["auth:203.0.113.7"]);
    });
});

describe("account deletion revokes Sign in with Apple", () => {
    async function fixture(appleSubInIdToken = "001234.apple") {
        const rsa = (await crypto.subtle.generateKey(
            {
                name: "RSASSA-PKCS1-v1_5",
                modulusLength: 2048,
                publicExponent: new Uint8Array([1, 0, 1]),
                hash: "SHA-256",
            },
            true,
            ["sign", "verify"],
        )) as CryptoKeyPair;
        const jwk = { ...(await crypto.subtle.exportKey("jwk", rsa.publicKey)), kid: "k" } as AppleJwk;
        const identityToken = async () => {
            const input = `${b64urlJson({ alg: "RS256", kid: "k" })}.${b64urlJson({
                iss: "https://appleid.apple.com",
                aud: "app.beock",
                exp: Math.floor(Date.now() / 1000) + 600,
                sub: "001234.apple",
            })}`;
            return `${input}.${b64url(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", rsa.privateKey, new TextEncoder().encode(input)))}`;
        };

        const ec = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, [
            "sign",
            "verify",
        ])) as CryptoKeyPair;
        const pkcs8 = Buffer.from(await crypto.subtle.exportKey("pkcs8", ec.privateKey)).toString("base64");
        const privateKey = `-----BEGIN PRIVATE KEY-----\n${pkcs8.match(/.{1,64}/g)!.join("\n")}\n-----END PRIVATE KEY-----`;

        const log: FetchLog = [];
        const appleFetch = async (url: string, init: RequestInit) => {
            const body = new URLSearchParams(String(init.body));
            log.push({ url, body });
            if (url.endsWith("/auth/token")) {
                if (body.get("code") !== "good-code") return new Response("{}", { status: 400 });
                const idToken = `${b64urlJson({ alg: "RS256" })}.${b64urlJson({ sub: appleSubInIdToken })}.sig`;
                return Response.json({ refresh_token: "r-token", access_token: "a-token", id_token: idToken });
            }
            return new Response(null, { status: 200 });
        };
        const { env, call } = setup(
            { APPLE_TEAM_ID: "TEAM123456", APPLE_KEY_ID: "KEY1234567", APPLE_PRIVATE_KEY: privateKey },
            new AppleKeyCache(async () => [jwk]),
            appleFetch,
        );
        const signIn = await call("POST", "/api/auth/apple", { identityToken: await identityToken() });
        return { env, call, log, ec, privateKey, token: signIn.body.token as string, user: signIn.body.user };
    }

    const userCount = async (env: Env) =>
        (await env.DB.prepare("SELECT COUNT(*) AS n FROM users").first<{ n: number }>())?.n;

    it("marks Apple accounts and requires a fresh authorization code", async () => {
        const f = await fixture();
        expect(f.user.apple).toBe(true);
        const res = await f.call("DELETE", "/api/account", undefined, f.token);
        expect(res.status).toBe(400);
        expect(await userCount(f.env)).toBe(1);
    });

    it("exchanges the code, revokes the refresh token, then deletes", async () => {
        const f = await fixture();
        const res = await f.call("DELETE", "/api/account", { authorizationCode: "good-code" }, f.token);
        expect(res.status).toBe(200);
        expect(res.body).toEqual({ ok: true, appleRevoked: true });
        expect(f.log.map((l) => l.url)).toEqual([
            "https://appleid.apple.com/auth/token",
            "https://appleid.apple.com/auth/revoke",
        ]);
        expect(f.log[1]!.body.get("token")).toBe("r-token");
        expect(f.log[1]!.body.get("token_type_hint")).toBe("refresh_token");
        expect(f.log[1]!.body.get("client_id")).toBe("app.beock");
        expect(await userCount(f.env)).toBe(0);
    });

    it("keeps the account when the code is bad or belongs to another Apple ID", async () => {
        const bad = await fixture();
        expect((await bad.call("DELETE", "/api/account", { authorizationCode: "bad-code" }, bad.token)).status).toBe(
            400,
        );
        expect(await userCount(bad.env)).toBe(1);

        const other = await fixture("999999.someone-else");
        const res = await other.call("DELETE", "/api/account", { authorizationCode: "good-code" }, other.token);
        expect(res.status).toBe(400);
        expect(res.body.error).toMatch(/doesn't match/);
        expect(other.log.some((l) => l.url.endsWith("/revoke"))).toBe(false);
        expect(await userCount(other.env)).toBe(1);
    });

    it("signs a client secret Apple can verify", async () => {
        const f = await fixture();
        const secret = await appleClientSecret({ teamId: "TEAM123456", keyId: "KEY1234567", privateKey: f.privateKey });
        const [head, body, sig] = secret.split(".") as [string, string, string];
        expect(JSON.parse(Buffer.from(head, "base64url").toString())).toEqual({ alg: "ES256", kid: "KEY1234567" });
        expect(JSON.parse(Buffer.from(body, "base64url").toString())).toMatchObject({
            iss: "TEAM123456",
            aud: "https://appleid.apple.com",
            sub: "app.beock",
        });
        const ok = await crypto.subtle.verify(
            { name: "ECDSA", hash: "SHA-256" },
            f.ec.publicKey,
            Buffer.from(sig, "base64url"),
            new TextEncoder().encode(`${head}.${body}`),
        );
        expect(ok).toBe(true);
    });

    it("still deletes email accounts with no body", async () => {
        const { env, call } = setup();
        const reg = await call("POST", "/api/auth/register", { email: "e@example.com", password: "longenough" });
        expect(reg.body.user.apple).toBe(false);
        expect((await call("DELETE", "/api/account", undefined, reg.body.token)).status).toBe(200);
        expect(await userCount(env)).toBe(0);
    });
});
