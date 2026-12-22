import {HttpError} from "./http";
import {
    TABLES,
    TABLE_BY_KIND,
    fromRow,
    toBinds,
    type ChangeSet,
    type Row,
    type TableSpec
} from "./schema";

const PULL_LIMIT = 500;
export const PUSH_LIMIT = 5000;

const SEQ = "(SELECT value FROM meta WHERE key = 'seq')";

export async function currentSeq(db: D1Database): Promise<number> {
    const row = await db.prepare("SELECT value FROM meta WHERE key = 'seq'").first<{
        value: number
    }>();
    return row?.value ?? 0;
}

/** Normalize a validated wire row into an object keyed by SQL column. */
function normalize(spec: TableSpec, row: Row): Record<string, string | number | null> {
    const binds = toBinds(spec, row);
    return Object.fromEntries(spec.columns.map((c, i) => [c.col, binds[i] ?? null]));
}

/**
 * Upsert rows (last-writer-wins on updated_at) and apply tombstones in one atomic D1 batch.
 * Each table is a single statement fed by a JSON array through json_each, so the statement count
 * stays small no matter how many rows a push carries, and sequence numbers can't interleave with
 * a concurrent push.
 */
export async function push(
    db: D1Database,
    userId: string,
    changes: ChangeSet,
): Promise<{ accepted: number; cursor: number }> {
    const statements: D1PreparedStatement[] = [];
    let offset = 0;

    for (const spec of TABLES) {
        const rows = changes[spec.changeKey] ?? [];
        if (!Array.isArray(rows)) throw new HttpError(400, `${spec.changeKey} must be a list`);
        if (rows.length === 0) continue;
        const json = JSON.stringify(rows.map((r) => normalize(spec, r)));
        const cols = spec.columns.map((c) => c.col);
        const selects = cols.map((c) => `json_extract(j.value, '$.${c}')`).join(", ");
        const updates = cols
            .filter((c) => c !== "id")
            .map((c) => `${c} = excluded.${c}`)
            .join(", ");
        statements.push(
            db
                .prepare(
                    `INSERT INTO ${spec.table} (user_id, ${cols.join(", ")}, deleted, seq) ` +
                    `SELECT ?3, ${selects}, 0, ${SEQ} + ?2 + j.key + 1
                     FROM json_each(?1) AS j
                     WHERE true ` +
                    `ON CONFLICT(user_id, id) DO UPDATE SET ${updates}, deleted = 0, seq = excluded.seq ` +
                    `WHERE excluded.updated_at >= ${spec.table}.updated_at`,
                )
                .bind(json, offset, userId),
        );
        offset += rows.length;
    }

    const deletionsByTable = new Map<TableSpec, { id: string; deletedAt: number }[]>();
    const deletions = changes.deletions ?? [];
    if (!Array.isArray(deletions)) throw new HttpError(400, "deletions must be a list");
    for (const d of deletions) {
        const spec = TABLE_BY_KIND.get(d?.kind);
        if (!spec || typeof d.id !== "string") continue;
        const list = deletionsByTable.get(spec) ?? [];
        list.push({id: d.id, deletedAt: Math.trunc(Number(d.deletedAt) || Date.now())});
        deletionsByTable.set(spec, list);
    }
    for (const [spec, list] of deletionsByTable) {
        statements.push(
            db
                .prepare(
                    `UPDATE ${spec.table}
                     SET deleted = 1, ` +
                    `updated_at = MAX(${spec.table}.updated_at, json_extract(j.value, '$.deletedAt')), ` +
                    `seq = ${SEQ} + ?2 + j.key + 1 ` +
                    `FROM json_each(?1) AS j WHERE ${spec.table}.user_id = ?3 AND ${spec.table}.id = json_extract(j.value, '$.id')`,
                )
                .bind(JSON.stringify(list), offset, userId),
        );
        offset += list.length;
    }

    if (offset === 0) return {accepted: 0, cursor: await currentSeq(db)};
    if (offset > PUSH_LIMIT) throw new HttpError(400, `push too large (${offset} rows, max ${PUSH_LIMIT})`);

    statements.push(db.prepare("UPDATE meta SET value = value + ?1 WHERE key = 'seq'").bind(offset));
    await db.batch(statements);
    return {accepted: offset, cursor: await currentSeq(db)};
}

/** Everything of one user's changed after `since`, oldest first, paged across all tables. */
export async function pull(
    db: D1Database,
    userId: string,
    since: number,
): Promise<{ changes: ChangeSet; cursor: number; hasMore: boolean }> {
    const fetched: { seq: number; spec: TableSpec; row: Row }[] = [];
    let anyTableFull = false;

    const results = await db.batch(
        TABLES.map((spec) =>
            db
                .prepare(`SELECT *
                          FROM ${spec.table}
                          WHERE user_id = ?3
                            AND seq > ?1
                          ORDER BY seq LIMIT ?2`)
                .bind(since, PULL_LIMIT, userId),
        ),
    );
    results.forEach((result, i) => {
        const spec = TABLES[i]!;
        const rows = (result.results ?? []) as Row[];
        if (rows.length === PULL_LIMIT) anyTableFull = true;
        for (const row of rows) fetched.push({seq: Number(row.seq), spec, row});
    });

    // Merge into one global page; every row with seq <= the page's max is included, so the
    // cursor never skips a row even when one table filled its page.
    fetched.sort((a, b) => a.seq - b.seq);
    const page = fetched.slice(0, PULL_LIMIT);

    // Send every key, even when empty, so clients can decode a fixed shape.
    const changes: ChangeSet = {deletions: []};
    for (const spec of TABLES) changes[spec.changeKey] = [];
    for (const {spec, row} of page) {
        if (row.deleted) {
            changes.deletions!.push({
                kind: spec.kind,
                id: String(row.id),
                deletedAt: Number(row.updated_at)
            });
        } else {
            (changes[spec.changeKey] ??= []).push(fromRow(spec, row));
        }
    }

    return {
        changes,
        cursor: page.length ? page[page.length - 1]!.seq : since,
        hasMore: page.length > 0 && (fetched.length > PULL_LIMIT || anyTableFull),
    };
}
