import { describe, expect, it } from "vitest";
import { makeD1 } from "./d1-shim";
import { createApp, type Env } from "../src/index";
import { AppleKeyCache, type AppleJwk } from "../src/apple";

const ORIGIN = "https://beock.test";

function setup(opts: { apiToken?: string; db?: D1Database; appleKeys?: AppleKeyCache } = {}) {
    const env: Env = { DB: opts.db ?? makeD1(), API_TOKEN: opts.apiToken, TIMEZONE: "UTC" };
    const app = createApp({ appleKeys: opts.appleKeys ?? new AppleKeyCache(async () => []) });
    const call = async (method: string, path: string, body?: unknown, token?: string) => {
        const headers: Record<string, string> = {
            "Content-Type": "application/json",
            Accept: "application/json, text/event-stream",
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

const day = (id: string, name: string) => ({ id, name, order: 1, updatedAt: 1000 });
const health = (value: number) => ({
    id: "steps:2026-12-15",
    metric: "steps",
    day: "2026-12-15",
    value,
    updatedAt: 1000,
});

describe("accounts", () => {
    it("registers, logs in and rejects a wrong password", async () => {
        const { call } = setup();
        const reg = await call("POST", "/api/auth/register", {
            email: " Me@Example.com ",
            password: "hunter22",
            name: "Me",
        });
        expect(reg.status).toBe(200);
        expect(reg.body.user).toMatchObject({ email: "me@example.com", name: "Me" });
        expect(reg.body.token).toMatch(/^[0-9a-f]{64}$/);

        expect(
            (await call("POST", "/api/auth/register", { email: "me@example.com", password: "another1" })).status,
        ).toBe(409);
        expect((await call("POST", "/api/auth/register", { email: "x@example.com", password: "short" })).status).toBe(
            400,
        );
        expect((await call("POST", "/api/auth/register", { email: "nope", password: "longenough" })).status).toBe(400);

        const ok = await call("POST", "/api/auth/login", { email: "ME@example.com", password: "hunter22" });
        expect(ok.status).toBe(200);
        expect(ok.body.user.id).toBe(reg.body.user.id);

        const bad = await call("POST", "/api/auth/login", { email: "me@example.com", password: "wrongpass" });
        expect(bad).toEqual({ status: 401, body: { error: "Wrong email or password" } });
        expect(
            (await call("POST", "/api/auth/login", { email: "ghost@example.com", password: "hunter22" })).status,
        ).toBe(401);

        const meRes = await call("GET", "/api/auth/me", undefined, ok.body.token);
        expect(meRes.body).toEqual({
            user: {
                id: reg.body.user.id,
                email: "me@example.com",
                name: "Me",
                apple: false,
                createdAt: expect.any(Number),
            },
        });

        expect((await call("POST", "/api/auth/logout", undefined, ok.body.token)).status).toBe(200);
        expect((await call("GET", "/api/auth/me", undefined, ok.body.token)).status).toBe(401);
        expect((await call("GET", "/api/auth/me", undefined, reg.body.token)).status).toBe(200);
    });

    it("keeps each user's rows separate even with colliding ids", async () => {
        const { call } = setup();
        const a = (await call("POST", "/api/auth/register", { email: "a@example.com", password: "password-a" })).body
            .token;
        const b = (await call("POST", "/api/auth/register", { email: "b@example.com", password: "password-b" })).body
            .token;

        await call("POST", "/api/sync/push", { planDays: [day("D1", "A push")], healthDaily: [health(100)] }, a);
        await call("POST", "/api/sync/push", { planDays: [day("D1", "B push")], healthDaily: [health(200)] }, b);
        // B tombstoning D1 must not touch A's D1.
        await call("POST", "/api/sync/push", { deletions: [{ kind: "planDay", id: "D1", deletedAt: 5000 }] }, b);

        const pa = (await call("GET", "/api/sync/pull?since=0", undefined, a)).body;
        expect(pa.changes.planDays).toEqual([day("D1", "A push")]);
        expect(pa.changes.healthDaily).toEqual([health(100)]);
        expect(pa.changes.deletions).toEqual([]);

        const pb = (await call("GET", "/api/sync/pull?since=0", undefined, b)).body;
        expect(pb.changes.planDays).toEqual([]);
        expect(pb.changes.deletions).toEqual([{ kind: "planDay", id: "D1", deletedAt: 5000 }]);
        expect(pb.changes.healthDaily).toEqual([health(200)]);

        expect((await call("GET", "/api/sync/pull?since=0")).status).toBe(401);
    });

    it("gives legacy rows to the first account only", async () => {
        const db = makeD1((raw) => {
            raw.exec("INSERT INTO plan_days (id, name, ord, updated_at, seq) VALUES ('OLD', 'Legacy', 1, 1000, 1)");
            raw.exec("UPDATE meta SET value = 1 WHERE key = 'seq'");
        });
        const { call } = setup({ db });
        const first = (await call("POST", "/api/auth/register", { email: "owner@example.com", password: "password1" }))
            .body.token;
        const second = (await call("POST", "/api/auth/register", { email: "other@example.com", password: "password2" }))
            .body.token;

        expect((await call("GET", "/api/sync/pull?since=0", undefined, first)).body.changes.planDays).toEqual([
            day("OLD", "Legacy"),
        ]);
        expect((await call("GET", "/api/sync/pull?since=0", undefined, second)).body.changes.planDays).toEqual([]);
    });

    it("deletes an account with its tokens and data", async () => {
        const { env, call } = setup();
        const reg = (await call("POST", "/api/auth/register", { email: "bye@example.com", password: "password1" }))
            .body;
        await call("POST", "/api/sync/push", { planDays: [day("D1", "Push")], healthDaily: [health(1)] }, reg.token);
        await call("GET", "/api/mcp-token", undefined, reg.token);
        await call("POST", "/api/auth/login", { email: "bye@example.com", password: "wrong" });

        expect((await call("DELETE", "/api/account", undefined, reg.token)).body).toEqual({
            ok: true,
            appleRevoked: false,
        });
        expect((await call("GET", "/api/auth/me", undefined, reg.token)).status).toBe(401);
        for (const table of ["users", "auth_tokens", "login_failures", "plan_days", "health_daily"]) {
            const row = await env.DB.prepare(`SELECT COUNT(*) AS n FROM ${table}`).first<{ n: number }>();
            expect(row?.n, table).toBe(0);
        }
        expect(
            (await call("POST", "/api/auth/login", { email: "bye@example.com", password: "password1" })).status,
        ).toBe(401);
    });

    it("tells bad input from server errors", async () => {
        const { env, call } = setup();
        const { token } = (await call("POST", "/api/auth/register", { email: "a@example.com", password: "password1" }))
            .body;
        for (const body of [{ planDays: [null] }, { planDays: {} }, { deletions: 1 }, { planDays: [{ id: "x" }] }])
            expect((await call("POST", "/api/sync/push", body, token)).status).toBe(400);
        expect((await call("POST", "/mcp/%E0%A4%A", {})).status).toBe(401);

        await env.DB.prepare("DROP TABLE set_logs").run();
        const failed = await call("GET", "/api/sync/pull?since=0", undefined, token);
        expect(failed.status).toBe(500);
        expect(failed.body.error).not.toMatch(/set_logs/);
    });

    it("falls back to API_TOKEN as the oldest user", async () => {
        const { call } = setup({ apiToken: "legacy-secret" });
        // Before any account exists the secret writes ownerless rows...
        await call("POST", "/api/sync/push", { planDays: [day("D1", "Push")] }, "legacy-secret");
        const owner = (await call("POST", "/api/auth/register", { email: "owner@example.com", password: "password1" }))
            .body;
        const other = (await call("POST", "/api/auth/register", { email: "other@example.com", password: "password2" }))
            .body;
        // ...which the first account claims, and afterwards the secret acts as that account.
        expect(
            (await call("GET", "/api/sync/pull?since=0", undefined, owner.token)).body.changes.planDays,
        ).toHaveLength(1);
        expect((await call("GET", "/api/auth/me", undefined, "legacy-secret")).body.user.id).toBe(owner.user.id);
        await call("POST", "/api/sync/push", { planDays: [day("D2", "Pull")] }, "legacy-secret");
        expect(
            (await call("GET", "/api/sync/pull?since=0", undefined, owner.token)).body.changes.planDays,
        ).toHaveLength(2);
        expect((await call("GET", "/api/sync/pull?since=0", undefined, other.token)).body.changes.planDays).toEqual([]);
        expect((await call("GET", "/api/auth/me", undefined, "wrong-secret")).status).toBe(401);
    });

    it("issues and rotates MCP tokens that only work on /mcp", async () => {
        const { call } = setup();
        const a = (await call("POST", "/api/auth/register", { email: "a@example.com", password: "password-a" })).body
            .token;
        const b = (await call("POST", "/api/auth/register", { email: "b@example.com", password: "password-b" })).body
            .token;
        await call("POST", "/api/sync/push", { planDays: [day("D1", "A day")] }, a);
        await call("POST", "/api/sync/push", { planDays: [day("D1", "B day")] }, b);

        const first = (await call("GET", "/api/mcp-token", undefined, a)).body;
        expect(first.url).toBe(`${ORIGIN}/mcp/${first.token}`);
        expect((await call("GET", "/api/mcp-token", undefined, a)).body).toMatchObject({ token: null, url: null });
        expect((await call("GET", "/api/sync/pull?since=0", undefined, first.token)).status).toBe(401);

        const getPlan = { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "get_plan", arguments: {} } };
        const viaPath = await call("POST", `/mcp/${first.token}`, getPlan);
        expect(JSON.parse(viaPath.body.result.content[0].text)).toMatchObject([{ day: "A day" }]);
        const viaSession = await call("POST", "/mcp", getPlan, b);
        expect(JSON.parse(viaSession.body.result.content[0].text)).toMatchObject([{ day: "B day" }]);

        const rotated = (await call("POST", "/api/mcp-token/rotate", undefined, a)).body;
        expect(rotated.token).not.toBe(first.token);
        expect((await call("POST", `/mcp/${first.token}`, getPlan)).status).toBe(401);
        expect((await call("POST", `/mcp/${rotated.token}`, getPlan)).status).toBe(200);
    });
});

describe("sign in with apple", () => {
    const b64url = (bytes: ArrayBuffer | Uint8Array) =>
        Buffer.from(bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes)).toString("base64url");

    async function appleFixture() {
        const pair = (await crypto.subtle.generateKey(
            {
                name: "RSASSA-PKCS1-v1_5",
                modulusLength: 2048,
                publicExponent: new Uint8Array([1, 0, 1]),
                hash: "SHA-256",
            },
            true,
            ["sign", "verify"],
        )) as CryptoKeyPair;
        const jwk = { ...(await crypto.subtle.exportKey("jwk", pair.publicKey)), kid: "test-key" } as AppleJwk;
        let fetches = 0;
        const keys = new AppleKeyCache(async () => (fetches++, [jwk]));
        const sign = async (claims: Record<string, unknown>, kid = "test-key") => {
            const head = b64url(new TextEncoder().encode(JSON.stringify({ alg: "RS256", kid })));
            const body = b64url(new TextEncoder().encode(JSON.stringify(claims)));
            const sig = await crypto.subtle.sign(
                "RSASSA-PKCS1-v1_5",
                pair.privateKey,
                new TextEncoder().encode(`${head}.${body}`),
            );
            return `${head}.${body}.${b64url(sig)}`;
        };
        const claims = (extra: Record<string, unknown> = {}) => ({
            iss: "https://appleid.apple.com",
            aud: "app.beock",
            exp: Math.floor(Date.now() / 1000) + 600,
            sub: "001234.apple",
            email: "Apple@PrivateRelay.AppleId.com",
            ...extra,
        });
        return { keys, sign, claims, fetches: () => fetches };
    }

    it("creates the account once and signs back in", async () => {
        const f = await appleFixture();
        const { call } = setup({ appleKeys: f.keys });
        const first = await call("POST", "/api/auth/apple", {
            identityToken: await f.sign(f.claims()),
            name: "Apple User",
        });
        expect(first.status).toBe(200);
        expect(first.body.user).toMatchObject({ email: "apple@privaterelay.appleid.com", name: "Apple User" });

        const again = await call("POST", "/api/auth/apple", { identityToken: await f.sign(f.claims()) });
        expect(again.body.user).toEqual(first.body.user);
        expect(again.body.token).not.toBe(first.body.token);
        expect(f.fetches()).toBe(1);
    });

    it("rejects bad tokens", async () => {
        const f = await appleFixture();
        const { call } = setup({ appleKeys: f.keys });
        const tries = [
            await f.sign(f.claims({ aud: "com.someone.else" })),
            await f.sign(f.claims({ iss: "https://evil.example" })),
            await f.sign(f.claims({ exp: Math.floor(Date.now() / 1000) - 10 })),
            await f.sign(f.claims(), "other-key"),
            (await f.sign(f.claims())).replace(/\.[^.]+$/, ".AAAA"),
            "not.a.jwt",
        ];
        for (const identityToken of tries) {
            expect((await call("POST", "/api/auth/apple", { identityToken })).status, identityToken).toBe(401);
        }
        expect((await call("POST", "/api/auth/apple", {})).status).toBe(400);
    });

    it("does not attach to a password account with the same email", async () => {
        const f = await appleFixture();
        const { call } = setup({ appleKeys: f.keys });
        const pw = (
            await call("POST", "/api/auth/register", { email: "apple@privaterelay.appleid.com", password: "password1" })
        ).body;
        const apple = (await call("POST", "/api/auth/apple", { identityToken: await f.sign(f.claims()) })).body;
        expect(apple.user.id).not.toBe(pw.user.id);
        expect(apple.user.email).toBeNull();
    });
});
