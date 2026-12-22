// Accounts, password hashing and bearer tokens. Tokens are 32 random bytes (hex); only their
// SHA-256 is stored, so a database leak can't be replayed.

import {TABLES} from "./schema";

export type TokenKind = "session" | "mcp";

export interface User {
    id: string;
    email: string | null;
    name: string | null;
    /** True when the account signs in with Apple; the app must confirm with Apple to delete it. */
    apple?: boolean;
    /** When the account was created (epoch ms). The app counts training from that week. */
    createdAt?: number;
}

export interface UserRow extends User {
    apple_sub: string | null;
    password_hash: string | null;
    password_salt: string | null;
    created_at: number;
}

/** Who a request is acting as. `tokenHash` is set only for stored (session or mcp) tokens. */
export interface Principal {
    userId: string;
    tokenHash?: string;
    kind?: TokenKind;
}

const encoder = new TextEncoder();
const PBKDF2_ITERATIONS = 100_000; // the Workers maximum
const TOUCH_INTERVAL_MS = 3600_000;

export const toHex = (bytes: ArrayBuffer | Uint8Array) =>
    [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");

function fromHex(hex: string): Uint8Array {
    const out = new Uint8Array(hex.length / 2);
    for (let i = 0; i < out.length; i++) out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
    return out;
}

export function randomHex(bytes: number): string {
    return toHex(crypto.getRandomValues(new Uint8Array(bytes)));
}

export async function sha256Hex(value: string): Promise<string> {
    return toHex(await crypto.subtle.digest("SHA-256", encoder.encode(value)));
}

/** Compares equal-length byte arrays without short-circuiting. */
export function constantTimeEqual(a: Uint8Array, b: Uint8Array): boolean {
    if (a.length !== b.length) return false;
    let diff = 0;
    for (let i = 0; i < a.length; i++) diff |= a[i]! ^ b[i]!;
    return diff === 0;
}

/** Constant-time string comparison (hashing first hides the length). */
export async function stringsMatch(a: string, b: string): Promise<boolean> {
    const [x, y] = await Promise.all([
        crypto.subtle.digest("SHA-256", encoder.encode(a)),
        crypto.subtle.digest("SHA-256", encoder.encode(b)),
    ]);
    return constantTimeEqual(new Uint8Array(x), new Uint8Array(y));
}

async function pbkdf2(password: string, salt: Uint8Array): Promise<Uint8Array> {
    const key = await crypto.subtle.importKey("raw", encoder.encode(password), "PBKDF2", false, ["deriveBits"]);
    const bits = await crypto.subtle.deriveBits(
        {name: "PBKDF2", hash: "SHA-256", salt, iterations: PBKDF2_ITERATIONS},
        key,
        256,
    );
    return new Uint8Array(bits);
}

export async function hashPassword(password: string): Promise<{ hash: string; salt: string }> {
    const salt = crypto.getRandomValues(new Uint8Array(16));
    return {hash: toHex(await pbkdf2(password, salt)), salt: toHex(salt)};
}

export async function verifyPassword(password: string, hash: string, salt: string): Promise<boolean> {
    return constantTimeEqual(await pbkdf2(password, fromHex(salt)), fromHex(hash));
}

export const publicUser = (u: User | UserRow): User => ({
    id: u.id,
    email: u.email ?? null,
    name: u.name ?? null,
    apple: "apple_sub" in u ? Boolean(u.apple_sub) : Boolean(u.apple),
    createdAt: "created_at" in u ? u.created_at : u.createdAt,
});

// MARK: Users

export function findUserByEmail(db: D1Database, email: string) {
    return db.prepare("SELECT * FROM users WHERE email = ?1").bind(email).first<UserRow>();
}

export function findUserByAppleSub(db: D1Database, sub: string) {
    return db.prepare("SELECT * FROM users WHERE apple_sub = ?1").bind(sub).first<UserRow>();
}

export function findUser(db: D1Database, id: string) {
    return db.prepare("SELECT * FROM users WHERE id = ?1").bind(id).first<UserRow>();
}

export async function oldestUserId(db: D1Database): Promise<string | null> {
    const row = await db.prepare("SELECT id FROM users ORDER BY created_at, rowid LIMIT 1").first<{
        id: string
    }>();
    return row?.id ?? null;
}

/**
 * Creates a user. In the same transaction, if this is the only user, it claims the rows that
 * predate accounts (user_id ''), so the original owner keeps their history.
 */
export async function createUser(
    db: D1Database,
    fields: {
        email?: string | null;
        name?: string | null;
        appleSub?: string | null;
        passwordHash?: string;
        passwordSalt?: string;
    },
): Promise<User> {
    const user: User = {
        id: crypto.randomUUID(),
        email: fields.email ?? null,
        name: fields.name ?? null,
        apple: Boolean(fields.appleSub),
        createdAt: Date.now(),
    };
    await db.batch([
        db
            .prepare(
                "INSERT INTO users (id, email, name, apple_sub, password_hash, password_salt, created_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            )
            .bind(
                user.id,
                user.email,
                user.name,
                fields.appleSub ?? null,
                fields.passwordHash ?? null,
                fields.passwordSalt ?? null,
                user.createdAt,
            ),
        ...TABLES.map((t) =>
            db
                .prepare(`UPDATE ${t.table}
                          SET user_id = ?1
                          WHERE user_id = ''
                            AND (SELECT COUNT(*) FROM users) = 1`)
                .bind(user.id),
        ),
    ]);
    return user;
}

/** Removes the user, their tokens and every data row they own. */
export async function deleteUser(db: D1Database, userId: string): Promise<void> {
    await db.batch([
        ...TABLES.map((t) => db.prepare(`DELETE
                                         FROM ${t.table}
                                         WHERE user_id = ?1`).bind(userId)),
        db.prepare("DELETE FROM auth_tokens WHERE user_id = ?1").bind(userId),
        db.prepare("DELETE FROM login_failures WHERE email = (SELECT email FROM users WHERE id = ?1)").bind(userId),
        db.prepare("DELETE FROM users WHERE id = ?1").bind(userId),
    ]);
}

// MARK: Tokens

export async function issueToken(db: D1Database, userId: string, kind: TokenKind): Promise<string> {
    const token = randomHex(32);
    const now = Date.now();
    await db
        .prepare(
            "INSERT INTO auth_tokens (token_hash, user_id, kind, created_at, last_used_at) VALUES (?1, ?2, ?3, ?4, ?4)",
        )
        .bind(await sha256Hex(token), userId, kind, now)
        .run();
    return token;
}

export async function revokeToken(db: D1Database, tokenHash: string): Promise<void> {
    await db.prepare("DELETE FROM auth_tokens WHERE token_hash = ?1").bind(tokenHash).run();
}

/**
 * Resolves a bearer token to a principal. `kinds` lists the stored token kinds accepted here.
 * The legacy API_TOKEN secret, when configured, acts as the oldest user (or '' before any exists).
 */
export async function authenticate(
    db: D1Database,
    token: string | null | undefined,
    kinds: TokenKind[],
    apiToken?: string,
): Promise<Principal | null> {
    if (!token) return null;
    if (apiToken && (await stringsMatch(token, apiToken))) {
        return {userId: (await oldestUserId(db)) ?? ""};
    }
    const tokenHash = await sha256Hex(token);
    const row = await db
        .prepare("SELECT user_id, kind, last_used_at FROM auth_tokens WHERE token_hash = ?1")
        .bind(tokenHash)
        .first<{ user_id: string; kind: TokenKind; last_used_at: number }>();
    if (!row || !kinds.includes(row.kind)) return null;
    const now = Date.now();
    if (now - row.last_used_at > TOUCH_INTERVAL_MS) {
        await db.prepare("UPDATE auth_tokens SET last_used_at = ?1 WHERE token_hash = ?2").bind(now, tokenHash).run();
    }
    return {userId: row.user_id, tokenHash, kind: row.kind};
}
