// Sign in with Apple token revocation (required by App Store guideline 5.1.1(v) when an account is
// deleted). The app re-authenticates with Apple to get a fresh authorization code; we exchange it
// for tokens and revoke the refresh token. Needs a Sign in with Apple key (.p8) from the developer
// portal: APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_PRIVATE_KEY (the PEM text).

import {APPLE_AUDIENCE, APPLE_ISSUER} from "./apple";

export interface AppleKeyConfig {
    teamId: string;
    keyId: string;
    privateKey: string;
}

export type AppleFetch = (url: string, init: RequestInit) => Promise<Response>;

const TOKEN_URL = "https://appleid.apple.com/auth/token";
const REVOKE_URL = "https://appleid.apple.com/auth/revoke";

const b64url = (bytes: Uint8Array) =>
    btoa(String.fromCharCode(...bytes))
        .replace(/\+/g, "-")
        .replace(/\//g, "_")
        .replace(/=+$/, "");
const b64urlJson = (value: unknown) => b64url(new TextEncoder().encode(JSON.stringify(value)));

function pemToPkcs8(pem: string): Uint8Array {
    const body = pem.replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "").replace(/\s+/g, "");
    return Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
}

/** The ES256 client secret Apple expects on /auth/token and /auth/revoke. Valid for 5 minutes. */
export async function appleClientSecret(config: AppleKeyConfig, now = Date.now()): Promise<string> {
    const key = await crypto.subtle.importKey(
        "pkcs8",
        pemToPkcs8(config.privateKey),
        {name: "ECDSA", namedCurve: "P-256"},
        false,
        ["sign"],
    );
    const iat = Math.floor(now / 1000);
    const signingInput = `${b64urlJson({alg: "ES256", kid: config.keyId})}.${b64urlJson({
        iss: config.teamId,
        iat,
        exp: iat + 300,
        aud: APPLE_ISSUER,
        sub: APPLE_AUDIENCE,
    })}`;
    // WebCrypto returns the raw r||s signature, which is the JWS ES256 format.
    const signature = new Uint8Array(
        await crypto.subtle.sign({
            name: "ECDSA",
            hash: "SHA-256"
        }, key, new TextEncoder().encode(signingInput)),
    );
    return `${signingInput}.${b64url(signature)}`;
}

function subjectOf(idToken: unknown): string | null {
    if (typeof idToken !== "string") return null;
    try {
        const payload = idToken.split(".")[1] ?? "";
        const json = atob(
            payload
                .replace(/-/g, "+")
                .replace(/_/g, "/")
                .padEnd(Math.ceil(payload.length / 4) * 4, "="),
        );
        const sub = (JSON.parse(json) as { sub?: unknown }).sub;
        return typeof sub === "string" ? sub : null;
    } catch {
        return null;
    }
}

export class AppleRevokeError extends Error {
}

/**
 * Exchanges the authorization code and revokes the resulting refresh token. Throws
 * AppleRevokeError if the code is invalid or belongs to a different Apple ID than `expectedSub`.
 */
export async function revokeWithAuthorizationCode(
    code: string,
    expectedSub: string,
    config: AppleKeyConfig,
    doFetch: AppleFetch = (url, init) => fetch(url, init),
): Promise<void> {
    const clientSecret = await appleClientSecret(config);
    const form = (fields: Record<string, string>) => ({
        method: "POST",
        headers: {"Content-Type": "application/x-www-form-urlencoded"},
        body: new URLSearchParams(fields).toString(),
    });

    const tokenRes = await doFetch(
        TOKEN_URL,
        form({
            client_id: APPLE_AUDIENCE,
            client_secret: clientSecret,
            code,
            grant_type: "authorization_code"
        }),
    );
    if (!tokenRes.ok) throw new AppleRevokeError("Couldn't confirm with Apple. Try again.");
    const tokens = (await tokenRes.json()) as {
        refresh_token?: string;
        access_token?: string;
        id_token?: string
    };
    if (subjectOf(tokens.id_token) !== expectedSub)
        throw new AppleRevokeError("That Apple ID doesn't match this account.");

    const token = tokens.refresh_token ?? tokens.access_token;
    if (!token) throw new AppleRevokeError("Couldn't confirm with Apple. Try again.");
    const revokeRes = await doFetch(
        REVOKE_URL,
        form({
            client_id: APPLE_AUDIENCE,
            client_secret: clientSecret,
            token,
            token_type_hint: tokens.refresh_token ? "refresh_token" : "access_token",
        }),
    );
    if (!revokeRes.ok) throw new AppleRevokeError("Couldn't revoke Apple sign-in. Try again.");
}
