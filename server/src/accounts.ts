// HTTP handlers for /api/auth/*, /api/account and /api/mcp-token.

import {verifyAppleIdentityToken, type AppleKeyCache} from "./apple";
import {
    AppleRevokeError,
    revokeWithAuthorizationCode,
    type AppleFetch,
    type AppleKeyConfig
} from "./appleRevoke";
import {
    createUser,
    deleteUser,
    findUser,
    findUserByAppleSub,
    findUserByEmail,
    hashPassword,
    issueToken,
    publicUser,
    revokeToken,
    verifyPassword,
    type Principal,
    type User,
} from "./auth";

export class HttpError extends Error {
    constructor(
        readonly status: number,
        message: string,
    ) {
        super(message);
    }
}

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const MAX_PASSWORD = 1024;
// Burned on unknown emails so login timing doesn't reveal which addresses have accounts.
const DUMMY_SALT = "00000000000000000000000000000000";
const DUMMY_HASH = "0".repeat(64);
// Per-email lockout: this many failed passwords within the window blocks further tries until it ends.
export const MAX_FAILED_LOGINS = 10;
export const FAILED_LOGIN_WINDOW_MS = 15 * 60_000;
const TOO_MANY = "Too many attempts. Try again in a few minutes.";

type Body = Record<string, unknown>;

export async function readBody(request: Request): Promise<Body> {
    try {
        const body = await request.json();
        if (body && typeof body === "object" && !Array.isArray(body)) return body as Body;
    } catch {
        // fall through
    }
    throw new HttpError(400, "Invalid JSON body");
}

function optionalName(value: unknown): string | null {
    if (typeof value !== "string") return null;
    const name = value.trim().slice(0, 100);
    return name || null;
}

function requireEmail(value: unknown): string {
    const email = typeof value === "string" ? value.trim().toLowerCase() : "";
    if (!EMAIL.test(email)) throw new HttpError(400, "Enter a valid email");
    return email;
}

const isUniqueViolation = (e: unknown) => e instanceof Error && /UNIQUE constraint failed/i.test(e.message);

async function signedIn(db: D1Database, user: User) {
    return {token: await issueToken(db, user.id, "session"), user: publicUser(user)};
}

export async function register(db: D1Database, body: Body) {
    const email = requireEmail(body.email);
    const password = body.password;
    if (typeof password !== "string" || password.length < 8)
        throw new HttpError(400, "Password must be at least 8 characters");
    if (password.length > MAX_PASSWORD) throw new HttpError(400, "Password is too long");
    if (await findUserByEmail(db, email)) throw new HttpError(409, "An account with this email already exists");

    const {hash, salt} = await hashPassword(password);
    try {
        const user = await createUser(db, {
            email,
            name: optionalName(body.name),
            passwordHash: hash,
            passwordSalt: salt,
        });
        return signedIn(db, user);
    } catch (e) {
        if (isUniqueViolation(e)) throw new HttpError(409, "An account with this email already exists");
        throw e;
    }
}

export async function login(db: D1Database, body: Body, now = Date.now()) {
    const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
    const password = typeof body.password === "string" ? body.password.slice(0, MAX_PASSWORD) : "";

    // Counted for unknown emails too, so the lockout doesn't reveal which addresses exist.
    const failures = email
        ? await db
            .prepare("SELECT count, window_start FROM login_failures WHERE email = ?1")
            .bind(email)
            .first<{ count: number; window_start: number }>()
        : null;
    const windowOpen = failures !== null && now - failures.window_start < FAILED_LOGIN_WINDOW_MS;
    if (windowOpen && failures.count >= MAX_FAILED_LOGINS) throw new HttpError(429, TOO_MANY);

    const user = email ? await findUserByEmail(db, email) : null;
    let ok = false;
    if (user?.password_hash && user.password_salt)
        ok = await verifyPassword(password, user.password_hash, user.password_salt);
    else await verifyPassword(password, DUMMY_HASH, DUMMY_SALT);

    if (!user || !ok) {
        if (email) {
            await db
                .prepare(
                    "INSERT INTO login_failures (email, count, window_start) VALUES (?1, 1, ?2) " +
                    "ON CONFLICT(email) DO UPDATE SET " +
                    "count = CASE WHEN ?2 - window_start < ?3 THEN count + 1 ELSE 1 END, " +
                    "window_start = CASE WHEN ?2 - window_start < ?3 THEN window_start ELSE ?2 END",
                )
                .bind(email, now, FAILED_LOGIN_WINDOW_MS)
                .run();
        }
        throw new HttpError(401, "Wrong email or password");
    }
    if (failures) await db.prepare("DELETE FROM login_failures WHERE email = ?1").bind(email).run();
    return signedIn(db, user);
}

export async function appleSignIn(db: D1Database, keys: AppleKeyCache, body: Body) {
    if (typeof body.identityToken !== "string" || !body.identityToken)
        throw new HttpError(400, "identityToken is required");
    let identity;
    try {
        identity = await verifyAppleIdentityToken(body.identityToken, keys);
    } catch (e) {
        throw new HttpError(401, e instanceof Error ? e.message : "Invalid identity token");
    }

    const name = optionalName(body.name);
    const existing = await findUserByAppleSub(db, identity.sub);
    if (existing) {
        // Apple only shares the name on the first sign-in, so fill it in if we never got it.
        if (!existing.name && name) {
            await db.prepare("UPDATE users SET name = ?1 WHERE id = ?2").bind(name, existing.id).run();
            existing.name = name;
        }
        return signedIn(db, existing);
    }

    // Never attach an Apple login to an existing password account by email: that email was never
    // verified by us. If it's taken, the Apple account is created without an email.
    const emailTaken = identity.email ? Boolean(await findUserByEmail(db, identity.email)) : false;
    try {
        const user = await createUser(db, {
            email: emailTaken ? null : identity.email,
            name,
            appleSub: identity.sub
        });
        return signedIn(db, user);
    } catch (e) {
        // A concurrent first sign-in with the same Apple ID won the race.
        const raced = isUniqueViolation(e) ? await findUserByAppleSub(db, identity.sub) : null;
        if (raced) return signedIn(db, raced);
        throw e;
    }
}

export async function me(db: D1Database, principal: Principal) {
    const user = principal.userId ? await findUser(db, principal.userId) : null;
    if (!user) throw new HttpError(401, "Not signed in");
    return {user: publicUser(user)};
}

export async function logout(db: D1Database, principal: Principal) {
    if (principal.tokenHash) await revokeToken(db, principal.tokenHash);
    return {ok: true};
}

export interface AppleRevokeDeps {
    config: AppleKeyConfig | null;
    fetch?: AppleFetch;
}

/**
 * Deletes the account and all its data. Apple accounts must send a fresh `authorizationCode` so
 * the Sign in with Apple grant can be revoked first; if revocation fails, nothing is deleted.
 * Without a configured Apple key the account is still deleted and `appleRevoked` is false.
 */
export async function deleteAccount(db: D1Database, principal: Principal, body: Body, apple: AppleRevokeDeps) {
    if (!principal.userId) throw new HttpError(401, "Not signed in");
    const user = await findUser(db, principal.userId);
    if (!user) throw new HttpError(401, "Not signed in");

    let appleRevoked = false;
    if (user.apple_sub && apple.config) {
        const code = typeof body.authorizationCode === "string" ? body.authorizationCode : "";
        if (!code) throw new HttpError(400, "Confirm with Apple to delete this account");
        try {
            await revokeWithAuthorizationCode(code, user.apple_sub, apple.config, apple.fetch);
        } catch (e) {
            throw new HttpError(
                400,
                e instanceof AppleRevokeError ? e.message : "Couldn't confirm with Apple. Try again.",
            );
        }
        appleRevoked = true;
    }
    await deleteUser(db, principal.userId);
    return {ok: true, appleRevoked};
}

const mcpUrl = (origin: string, token: string) => `${origin}/mcp/${token}`;

/**
 * Tokens are stored hashed, so an existing MCP token can't be shown again. If one exists this
 * returns token and url as null; rotate to get a fresh one.
 */
export async function getMcpToken(db: D1Database, principal: Principal, origin: string) {
    if (!principal.userId) throw new HttpError(401, "Not signed in");
    const existing = await db
        .prepare(
            "SELECT created_at FROM auth_tokens WHERE user_id = ?1 AND kind = 'mcp' ORDER BY created_at DESC LIMIT 1",
        )
        .bind(principal.userId)
        .first<{ created_at: number }>();
    if (existing) return {token: null, url: null, createdAt: existing.created_at};
    const token = await issueToken(db, principal.userId, "mcp");
    return {token, url: mcpUrl(origin, token), createdAt: Date.now()};
}

export async function rotateMcpToken(db: D1Database, principal: Principal, origin: string) {
    if (!principal.userId) throw new HttpError(401, "Not signed in");
    await db.prepare("DELETE FROM auth_tokens WHERE user_id = ?1 AND kind = 'mcp'").bind(principal.userId).run();
    const token = await issueToken(db, principal.userId, "mcp");
    return {token, url: mcpUrl(origin, token), createdAt: Date.now()};
}
