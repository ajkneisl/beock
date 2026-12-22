// Wire format shared with the iOS app (ios/BeockKit/Sources/BeockKit/Sync/SyncDTOs.swift).
// Each synced table is described once; push, pull and the MCP tools derive SQL from it.

import {HttpError} from "./http";

export type ColumnKind = "text" | "int" | "real" | "bool";

export interface Column {
    /** SQL column */
    col: string;
    /** JSON key on the wire */
    key: string;
    kind: ColumnKind;
    nullable?: boolean;
}

export interface TableSpec {
    table: string;
    /** ChangeSet key */
    changeKey: ChangeKey;
    /** SyncKind raw value used in deletions */
    kind: string;
    columns: Column[];
}

export type ChangeKey =
    "exercises"
    | "planDays"
    | "planSlots"
    | "sessions"
    | "setLogs"
    | "healthDaily";

const c = (col: string, key: string, kind: ColumnKind, nullable = false): Column => ({
    col,
    key,
    kind,
    nullable
});

export const TABLES: TableSpec[] = [
    {
        table: "exercises",
        changeKey: "exercises",
        kind: "exercise",
        columns: [
            c("id", "id", "text"),
            c("name", "name", "text"),
            c("equipment", "equipment", "text"),
            c("increment", "increment", "real"),
            c("per_side", "perSide", "bool"),
            c("base_weight", "baseWeight", "real", true),
            c("muscle", "muscle", "text"),
            c("category", "category", "text"),
            c("updated_at", "updatedAt", "int"),
        ],
    },
    {
        table: "plan_days",
        changeKey: "planDays",
        kind: "planDay",
        columns: [
            c("id", "id", "text"),
            c("name", "name", "text"),
            c("ord", "order", "int"),
            c("weekday", "weekday", "int", true),
            c("minute_of_day", "minuteOfDay", "int", true),
            c("updated_at", "updatedAt", "int"),
        ],
    },
    {
        table: "plan_slots",
        changeKey: "planSlots",
        kind: "planSlot",
        columns: [
            c("id", "id", "text"),
            c("day_id", "dayId", "text", true),
            c("exercise_id", "exerciseId", "text", true),
            c("ord", "order", "int"),
            c("sets", "sets", "int"),
            c("rep_min", "repMin", "int"),
            c("rep_max", "repMax", "int"),
            c("notes", "notes", "text"),
            c("rest_seconds", "restSeconds", "int"),
            c("superset_group", "supersetGroup", "text", true),
            c("archived", "archived", "bool"),
            c("target_weight", "targetWeight", "real", true),
            c("target_weight_set_at", "targetWeightSetAt", "int", true),
            c("updated_at", "updatedAt", "int"),
        ],
    },
    {
        table: "sessions",
        changeKey: "sessions",
        kind: "session",
        columns: [
            c("id", "id", "text"),
            c("day_id", "dayId", "text", true),
            c("started_at", "startedAt", "int"),
            c("ended_at", "endedAt", "int", true),
            c("notes", "notes", "text"),
            c("updated_at", "updatedAt", "int"),
        ],
    },
    {
        table: "set_logs",
        changeKey: "setLogs",
        kind: "setLog",
        columns: [
            c("id", "id", "text"),
            c("session_id", "sessionId", "text", true),
            c("slot_id", "slotId", "text", true),
            c("set_number", "setNumber", "int"),
            c("weight", "weight", "real"),
            c("reps", "reps", "int", true),
            c("rest_seconds", "restSeconds", "int", true),
            c("completed_at", "completedAt", "int"),
            c("updated_at", "updatedAt", "int"),
        ],
    },
    {
        table: "health_daily",
        changeKey: "healthDaily",
        kind: "healthDaily",
        columns: [
            c("id", "id", "text"),
            c("metric", "metric", "text"),
            c("day", "day", "text"),
            c("value", "value", "real"),
            c("updated_at", "updatedAt", "int"),
        ],
    },
];

export const TABLE_BY_KIND = new Map(TABLES.map((t) => [t.kind, t]));

export type Row = Record<string, unknown>;

export interface Deletion {
    kind: string;
    id: string;
    deletedAt: number;
}

export type ChangeSet = Partial<Record<ChangeKey, Row[]>> & { deletions?: Deletion[] };

/** Validate and convert a wire object into SQL bind values, or throw. */
export function toBinds(spec: TableSpec, row: Row): (string | number | null)[] {
    if (!row || typeof row !== "object") throw new HttpError(400, `${spec.table} rows must be objects`);
    return spec.columns.map(({key, kind, nullable}) => {
        const value = row[key];
        if (value === null || value === undefined) {
            if (nullable) return null;
            if (kind === "text" && key === "notes") return "";
            throw new HttpError(400, `${spec.table}.${key} is required`);
        }
        switch (kind) {
            case "text":
                if (typeof value !== "string") throw new HttpError(400, `${spec.table}.${key} must be a string`);
                return value;
            case "int":
                if (typeof value !== "number" || !Number.isFinite(value))
                    throw new HttpError(400, `${spec.table}.${key} must be a number`);
                return Math.trunc(value);
            case "real":
                if (typeof value !== "number" || !Number.isFinite(value))
                    throw new HttpError(400, `${spec.table}.${key} must be a number`);
                return value;
            case "bool":
                return value ? 1 : 0;
        }
    });
}

/** Convert a SQL row back to the wire object. */
export function fromRow(spec: TableSpec, row: Row): Row {
    const out: Row = {};
    for (const {col, key, kind} of spec.columns) {
        const value = row[col];
        if (value === null || value === undefined) continue;
        out[key] = kind === "bool" ? Boolean(value) : value;
    }
    return out;
}
