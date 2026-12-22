// Minimal D1 stand-in over node:sqlite so sync SQL runs against a real SQLite engine in tests.
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";

class Stmt {
    constructor(
        private db: DatabaseSync,
        readonly sql: string,
        readonly params: unknown[] = [],
    ) {}
    bind(...params: unknown[]) {
        return new Stmt(this.db, this.sql, params);
    }
    private prepared() {
        return this.db.prepare(this.sql);
    }
    async first<T>() {
        return (this.prepared().get(...(this.params as never[])) ?? null) as T | null;
    }
    async all<T>() {
        return { results: this.prepared().all(...(this.params as never[])) as T[], meta: { changes: 0 } };
    }
    async run() {
        const r = this.prepared().run(...(this.params as never[]));
        return { results: [], meta: { changes: Number(r.changes) } };
    }
    exec() {
        const p = this.prepared();
        if (/^\s*(SELECT|WITH)/i.test(this.sql) || /RETURNING/i.test(this.sql)) {
            return { results: p.all(...(this.params as never[])), meta: { changes: 0 } };
        }
        const r = p.run(...(this.params as never[]));
        return { results: [], meta: { changes: Number(r.changes) } };
    }
}

export const MIGRATIONS = ["0001_init.sql", "0002_accounts.sql", "0003_login_limits.sql", "0004_base_weight.sql"];

/** A fresh in-memory database. `beforeLast` runs before the last migration, on rows from before it. */
export function makeD1(beforeLast?: (db: DatabaseSync) => void): D1Database {
    const db = new DatabaseSync(":memory:");
    MIGRATIONS.forEach((file, i) => {
        if (i === MIGRATIONS.length - 1) beforeLast?.(db);
        db.exec(readFileSync(new URL(`../migrations/${file}`, import.meta.url), "utf8"));
    });
    const d1 = {
        prepare: (sql: string) => new Stmt(db, sql),
        async batch(stmts: Stmt[]) {
            db.exec("BEGIN");
            try {
                const out = stmts.map((s) => s.exec());
                db.exec("COMMIT");
                return out;
            } catch (e) {
                db.exec("ROLLBACK");
                throw e;
            }
        },
    };
    return d1 as unknown as D1Database;
}
