// Sign in with Apple: verifies the identity token (an RS256 JWT) the app gets from
// ASAuthorizationAppleIDCredential against Apple's published signing keys.

export const APPLE_ISSUER = "https://appleid.apple.com";
export const APPLE_AUDIENCE = "app.beock";
const KEYS_URL = "https://appleid.apple.com/auth/keys";
const CACHE_MS = 24 * 3600_000;

export interface AppleJwk extends JsonWebKey {
    kid: string;
}

export type AppleKeyFetcher = () => Promise<AppleJwk[]>;

export interface AppleIdentity {
    sub: string;
    email: string | null;
}

export const fetchAppleKeys: AppleKeyFetcher = async () => {
    const res = await fetch(KEYS_URL);
    if (!res.ok) throw new Error(`Apple keys request failed (${res.status})`);
    const body = (await res.json()) as { keys?: AppleJwk[] };
    return body.keys ?? [];
};

/** Caches Apple's JWKS in memory, refetching on expiry or when a token names an unknown key. */
export class AppleKeyCache {
    private keys: AppleJwk[] = [];
    private fetchedAt = 0;

    constructor(private readonly fetcher: AppleKeyFetcher = fetchAppleKeys) {
    }

    async get(kid: string): Promise<AppleJwk | undefined> {
        const fresh = Date.now() - this.fetchedAt < CACHE_MS;
        let key = fresh ? this.keys.find((k) => k.kid === kid) : undefined;
        if (!key) {
            this.keys = await this.fetcher();
            this.fetchedAt = Date.now();
            key = this.keys.find((k) => k.kid === kid);
        }
        return key;
    }
}

function base64UrlDecode(input: string): Uint8Array {
    const b64 = input
        .replace(/-/g, "+")
        .replace(/_/g, "/")
        .padEnd(Math.ceil(input.length / 4) * 4, "=");
    return Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
}

const decodeJson = (part: string) =>
    JSON.parse(new TextDecoder().decode(base64UrlDecode(part))) as Record<string, unknown>;

/** Returns the verified identity, or throws with a short reason. */
export async function verifyAppleIdentityToken(
    token: string,
    keys: AppleKeyCache,
    now = Date.now(),
): Promise<AppleIdentity> {
    const parts = token.split(".");
    if (parts.length !== 3) throw new Error("Malformed identity token");
    const [headerPart, payloadPart, signaturePart] = parts as [string, string, string];

    let header: Record<string, unknown>;
    let payload: Record<string, unknown>;
    try {
        header = decodeJson(headerPart);
        payload = decodeJson(payloadPart);
    } catch {
        throw new Error("Malformed identity token");
    }
    if (header.alg !== "RS256" || typeof header.kid !== "string") throw new Error("Unsupported identity token");

    const jwk = await keys.get(header.kid);
    if (!jwk) throw new Error("Unknown signing key");
    const key = await crypto.subtle.importKey(
        "jwk",
        {kty: jwk.kty, n: jwk.n, e: jwk.e, alg: "RS256", ext: true},
        {name: "RSASSA-PKCS1-v1_5", hash: "SHA-256"},
        false,
        ["verify"],
    );
    const valid = await crypto.subtle.verify(
        "RSASSA-PKCS1-v1_5",
        key,
        base64UrlDecode(signaturePart),
        new TextEncoder().encode(`${headerPart}.${payloadPart}`),
    );
    if (!valid) throw new Error("Invalid signature");

    const aud = payload.aud;
    if (payload.iss !== APPLE_ISSUER) throw new Error("Wrong issuer");
    if (!(aud === APPLE_AUDIENCE || (Array.isArray(aud) && aud.includes(APPLE_AUDIENCE))))
        throw new Error("Wrong audience");
    if (typeof payload.exp !== "number" || payload.exp * 1000 <= now) throw new Error("Identity token expired");
    if (typeof payload.sub !== "string" || !payload.sub) throw new Error("Missing subject");

    const email = typeof payload.email === "string" ? payload.email.trim().toLowerCase() : null;
    return {sub: payload.sub, email: email || null};
}
