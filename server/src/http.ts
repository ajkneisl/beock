// Request bodies and errors shared by the HTTP handlers.

/** An error whose message is meant for the client. Anything else is reported as a plain 500. */
export class HttpError extends Error {
    constructor(
        readonly status: number,
        message: string,
    ) {
        super(message);
    }
}

export type Body = Record<string, unknown>;

export async function readBody(request: Request): Promise<Body> {
    try {
        const body = await request.json();
        if (body && typeof body === "object" && !Array.isArray(body)) return body as Body;
    } catch {
        // fall through
    }
    throw new HttpError(400, "Invalid JSON body");
}

/** A body is optional on DELETE /api/account (only Apple accounts send one). */
export async function optionalBody(request: Request): Promise<Body> {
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
