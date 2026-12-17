// Plan edits for the MCP tools. Every change is written through `push`, exactly like an edit made
// on the phone: whole rows in the wire format, last-writer-wins on updatedAt, and tombstones for
// deletions. So ordering, sequence numbers and conflict handling are the same, and the phone gets
// the change on its next sync.

import {TABLE_BY_KIND, fromRow, type Row} from "./schema";
import {push} from "./sync";

export const EQUIPMENT = ["machine", "cable", "dumbbell", "barbell", "plateLoaded", "bodyweight", "other"] as const;
export const MUSCLES = [
    "chest",
    "back",
    "shoulders",
    "rearDelts",
    "biceps",
    "triceps",
    "quads",
    "hamstrings",
    "glutes",
    "calves",
    "core",
] as const;
export type Equipment = (typeof EQUIPMENT)[number];
export type Muscle = (typeof MUSCLES)[number];

/** Same mapping as the app's `Muscle.category`. */
export function categoryOfMuscle(muscle: Muscle): "push" | "pull" | "legs" | "core" {
    switch (muscle) {
        case "chest":
        case "shoulders":
        case "triceps":
            return "push";
        case "back":
        case "rearDelts":
        case "biceps":
            return "pull";
        case "quads":
        case "hamstrings":
        case "glutes":
        case "calves":
            return "legs";
        case "core":
            return "core";
    }
}

/** Same as the app's `Equipment.defaultIncrement`. */
export const defaultIncrement = (equipment: Equipment) => (equipment === "plateLoaded" ? 10 : 5);

/** The app writes ids with `UUID.uuidString` (uppercase); match it so the phone's edits upsert the same row. */
export const newId = () => crypto.randomUUID().toUpperCase();

type Kind = "exercise" | "planDay" | "planSlot";
const TABLE: Record<Kind, string> = {
    exercise: "exercises",
    planDay: "plan_days",
    planSlot: "plan_slots"
};

/** One live row in wire format (keys as the app sends them), found case-insensitively by id. */
async function getRow(db: D1Database, userId: string, kind: Kind, id: string): Promise<Row> {
    const spec = TABLE_BY_KIND.get(kind)!;
    const row = await db
        .prepare(`SELECT *
                  FROM ${TABLE[kind]}
                  WHERE user_id = ?1
                    AND id = ?2 COLLATE NOCASE
                    AND deleted = 0`)
        .bind(userId, id)
        .first<Row>();
    if (!row) throw new Error(`No ${kind} with id ${id}`);
    return fromRow(spec, row);
}

async function listRows(db: D1Database, userId: string, kind: Kind, where = "", ...binds: unknown[]): Promise<Row[]> {
    const spec = TABLE_BY_KIND.get(kind)!;
    const {results} = await db
        .prepare(`SELECT *
                  FROM ${TABLE[kind]}
                  WHERE user_id = ?1
                    AND deleted = 0 ${where}`)
        .bind(userId, ...binds)
        .all<Row>();
    return (results ?? []).map((r) => fromRow(spec, r));
}

/** Active slots of a day, in order. */
const daySlots = async (db: D1Database, userId: string, dayId: string) =>
    (await listRows(db, userId, "planSlot", "AND day_id = ?2 COLLATE NOCASE AND archived = 0", dayId)).sort(
        (a, b) => Number(a.order) - Number(b.order),
    );

/** Renumbers 1...n and returns only the rows whose order changed. */
function renumber(rows: Row[], now: number): Row[] {
    return rows.flatMap((row, i) => (row.order === i + 1 ? [] : [{
        ...row,
        order: i + 1,
        updatedAt: now
    }]));
}

/** Insert `item` at a 1-based position (end when omitted) and renumber. */
function placeAt<T>(list: T[], item: T, position?: number): T[] {
    const index = position === undefined ? list.length : Math.min(Math.max(position - 1, 0), list.length);
    return [...list.slice(0, index), item, ...list.slice(index)];
}

// MARK: Exercises

export async function listExercises(db: D1Database, userId: string) {
    const [exercises, slots, days] = await Promise.all([
        listRows(db, userId, "exercise"),
        listRows(db, userId, "planSlot", "AND archived = 0"),
        listRows(db, userId, "planDay"),
    ]);
    const dayName = new Map(days.map((d) => [String(d.id), String(d.name)]));
    return exercises
        .map((e) => ({
            exerciseId: e.id,
            name: e.name,
            equipment: e.equipment,
            muscle: e.muscle,
            category: e.category,
            incrementLb: e.increment,
            startingWeightLb: e.baseWeight ?? 0,
            perSide: Boolean(e.perSide),
            onDays: slots.filter((s) => s.exerciseId === e.id).map((s) => dayName.get(String(s.dayId)) ?? "?"),
        }))
        .sort((a, b) => String(a.name).localeCompare(String(b.name)));
}

export async function createExercise(
    db: D1Database,
    userId: string,
    fields: {
        name: string;
        equipment: Equipment;
        muscle: Muscle;
        incrementLb?: number;
        startingWeightLb?: number;
        perSide?: boolean;
    },
) {
    const name = fields.name.trim();
    const existing = (await listRows(db, userId, "exercise")).find(
        (e) => String(e.name).toLowerCase() === name.toLowerCase(),
    );
    if (existing)
        return {
            exerciseId: existing.id,
            created: false,
            note: "An exercise with this name already exists."
        };
    const row: Row = {
        id: newId(),
        name,
        equipment: fields.equipment,
        increment: fields.incrementLb ?? defaultIncrement(fields.equipment),
        baseWeight: fields.startingWeightLb ?? 0,
        perSide: fields.perSide ?? false,
        muscle: fields.muscle,
        category: categoryOfMuscle(fields.muscle),
        updatedAt: Date.now(),
    };
    await push(db, userId, {exercises: [row]});
    return {exerciseId: row.id, created: true};
}

export async function updateExercise(
    db: D1Database,
    userId: string,
    id: string,
    fields: {
        name?: string;
        equipment?: Equipment;
        muscle?: Muscle;
        incrementLb?: number;
        startingWeightLb?: number;
        perSide?: boolean;
    },
) {
    const row = await getRow(db, userId, "exercise", id);
    const next: Row = {...row, updatedAt: Date.now()};
    if (fields.name !== undefined) next.name = fields.name.trim();
    if (fields.equipment !== undefined) next.equipment = fields.equipment;
    if (fields.muscle !== undefined) {
        next.muscle = fields.muscle;
        next.category = categoryOfMuscle(fields.muscle);
    }
    if (fields.incrementLb !== undefined) next.increment = fields.incrementLb;
    if (fields.startingWeightLb !== undefined) next.baseWeight = fields.startingWeightLb;
    if (fields.perSide !== undefined) next.perSide = fields.perSide;
    await push(db, userId, {exercises: [next]});
    return {exerciseId: row.id, muscle: next.muscle, category: next.category};
}

// MARK: Slots

export interface SlotFields {
    sets?: number;
    repMin?: number;
    repMax?: number;
    restSeconds?: number;
    notes?: string;
    targetWeightLb?: number;
    /** "" or null clears it. */
    supersetGroup?: string | null;
}

function applySlotFields(row: Row, fields: SlotFields, now: number): Row {
    const next: Row = {...row, updatedAt: now};
    if (fields.sets !== undefined) next.sets = fields.sets;
    if (fields.repMin !== undefined) next.repMin = fields.repMin;
    if (fields.repMax !== undefined) next.repMax = fields.repMax;
    if (fields.restSeconds !== undefined) next.restSeconds = fields.restSeconds;
    if (fields.notes !== undefined) next.notes = fields.notes;
    if (fields.targetWeightLb !== undefined) {
        next.targetWeight = fields.targetWeightLb;
        next.targetWeightSetAt = now;
    }
    if (fields.supersetGroup !== undefined) {
        const group = fields.supersetGroup?.trim();
        if (group) next.supersetGroup = group;
        else delete next.supersetGroup;
    }
    if (Number(next.repMin) > Number(next.repMax)) throw new Error("repMin can't be above repMax");
    return next;
}

export async function updateSlot(db: D1Database, userId: string, id: string, fields: SlotFields) {
    const row = await getRow(db, userId, "planSlot", id);
    if (Object.values(fields).every((v) => v === undefined)) throw new Error("Nothing to change");
    await push(db, userId, {planSlots: [applySlotFields(row, fields, Date.now())]});
    return {updated: row.id};
}

export async function addSlot(
    db: D1Database,
    userId: string,
    dayId: string,
    exerciseId: string,
    fields: SlotFields & { sets: number; repMin: number; repMax: number; position?: number },
) {
    const day = await getRow(db, userId, "planDay", dayId);
    const exercise = await getRow(db, userId, "exercise", exerciseId);
    const now = Date.now();
    const base: Row = {
        id: newId(),
        dayId: day.id,
        exerciseId: exercise.id,
        order: 0,
        sets: fields.sets,
        repMin: fields.repMin,
        repMax: fields.repMax,
        notes: "",
        restSeconds: 90,
        archived: false,
        updatedAt: now,
    };
    const slot = applySlotFields(base, fields, now);
    const ordered = placeAt(await daySlots(db, userId, String(day.id)), slot, fields.position);
    const changed = renumber(ordered, now);
    const written = changed.some((r) => r.id === slot.id)
        ? changed
        : [...changed, {...slot, order: ordered.indexOf(slot) + 1}];
    await push(db, userId, {planSlots: written});
    return {
        slotId: slot.id,
        day: day.name,
        exercise: exercise.name,
        position: ordered.indexOf(slot) + 1
    };
}

/** Archive a slot: off the plan, history kept (what "remove" does in the app). */
export async function archiveSlot(db: D1Database, userId: string, id: string) {
    const row = await getRow(db, userId, "planSlot", id);
    const now = Date.now();
    const remaining = (await daySlots(db, userId, String(row.dayId))).filter((s) => s.id !== row.id);
    await push(db, userId, {
        planSlots: [{
            ...row,
            archived: true,
            updatedAt: now
        }, ...renumber(remaining, now)]
    });
    return {archived: row.id};
}

/** Swap the exercise in a slot: the old slot is archived with its history, a new one takes its place. */
export async function replaceSlotExercise(
    db: D1Database,
    userId: string,
    slotId: string,
    exerciseId: string,
    fields: SlotFields,
) {
    const old = await getRow(db, userId, "planSlot", slotId);
    const exercise = await getRow(db, userId, "exercise", exerciseId);
    const now = Date.now();
    const {targetWeight: _w, targetWeightSetAt: _t, ...kept} = old;
    const replacement = applySlotFields({
        ...kept,
        id: newId(),
        exerciseId: exercise.id,
        updatedAt: now
    }, fields, now);
    await push(db, userId, {planSlots: [{...old, archived: true, updatedAt: now}, replacement]});
    return {archived: old.id, slotId: replacement.id, exercise: exercise.name};
}

export async function reorderDay(db: D1Database, userId: string, dayId: string, slotIds: string[]) {
    const day = await getRow(db, userId, "planDay", dayId);
    const slots = await daySlots(db, userId, String(day.id));
    const byId = new Map(slots.map((s) => [String(s.id).toUpperCase(), s]));
    const listed = slotIds.map((id) => byId.get(id.toUpperCase()));
    if (listed.some((s) => !s) || new Set(slotIds.map((s) => s.toUpperCase())).size !== slotIds.length) {
        throw new Error("slotIds must be distinct active slots of this day (see get_plan)");
    }
    // Slots not listed keep their relative order after the listed ones.
    const rest = slots.filter((s) => !listed.includes(s));
    const now = Date.now();
    await push(db, userId, {planSlots: renumber([...(listed as Row[]), ...rest], now)});
    return {day: day.name, order: [...(listed as Row[]), ...rest].map((s) => s.id)};
}

// MARK: Days

/** "HH:MM" -> minutes after midnight; null clears. */
function minuteOfDay(time: string | null | undefined): number | null | undefined {
    if (time === undefined || time === null) return time;
    const match = /^(\d{1,2}):(\d{2})$/.exec(time.trim());
    if (!match || Number(match[1]) > 23 || Number(match[2]) > 59) throw new Error("time must be HH:MM (24-hour)");
    return Number(match[1]) * 60 + Number(match[2]);
}

export interface DayFields {
    name?: string;
    /** 1 = Sunday ... 7 = Saturday; null unschedules. */
    weekday?: number | null;
    time?: string | null;
    position?: number;
}

function applyDayFields(row: Row, fields: DayFields, now: number): Row {
    const next: Row = {...row, updatedAt: now};
    if (fields.name !== undefined) next.name = fields.name.trim();
    if (fields.weekday !== undefined) {
        if (fields.weekday === null) delete next.weekday;
        else next.weekday = fields.weekday;
    }
    const minutes = minuteOfDay(fields.time);
    if (minutes !== undefined) {
        if (minutes === null) delete next.minuteOfDay;
        else next.minuteOfDay = minutes;
    }
    return next;
}

const allDays = async (db: D1Database, userId: string) =>
    (await listRows(db, userId, "planDay")).sort((a, b) => Number(a.order) - Number(b.order));

export async function createDay(db: D1Database, userId: string, fields: DayFields & {
    name: string
}) {
    const now = Date.now();
    const day = applyDayFields({
        id: newId(),
        name: fields.name,
        order: 0,
        updatedAt: now
    }, fields, now);
    const ordered = placeAt(await allDays(db, userId), day, fields.position);
    const changed = renumber(ordered, now);
    const written = changed.some((r) => r.id === day.id)
        ? changed
        : [...changed, {...day, order: ordered.indexOf(day) + 1}];
    await push(db, userId, {planDays: written});
    return {dayId: day.id, name: day.name, position: ordered.indexOf(day) + 1};
}

export async function updateDay(db: D1Database, userId: string, id: string, fields: DayFields) {
    const row = await getRow(db, userId, "planDay", id);
    if (Object.values(fields).every((v) => v === undefined)) throw new Error("Nothing to change");
    const now = Date.now();
    const next = applyDayFields(row, fields, now);
    let written: Row[] = [next];
    if (fields.position !== undefined) {
        const others = (await allDays(db, userId)).filter((d) => d.id !== row.id);
        const ordered = placeAt(others, next, fields.position);
        written = renumber(ordered, now);
        if (!written.some((r) => r.id === row.id)) written.push({
            ...next,
            order: ordered.indexOf(next) + 1
        });
    }
    await push(db, userId, {planDays: written});
    return {dayId: row.id, name: next.name};
}

/**
 * Deletes a day and its slots, as deleting a day in the app does. Logged sessions and sets stay,
 * but their sets no longer belong to a planned exercise.
 */
export async function deleteDay(db: D1Database, userId: string, id: string) {
    const row = await getRow(db, userId, "planDay", id);
    const now = Date.now();
    const slots = await listRows(db, userId, "planSlot", "AND day_id = ?2 COLLATE NOCASE", String(row.id));
    const remaining = (await allDays(db, userId)).filter((d) => d.id !== row.id);
    await push(db, userId, {
        planDays: renumber(remaining, now),
        deletions: [
            {kind: "planDay", id: String(row.id), deletedAt: now},
            ...slots.map((s) => ({kind: "planSlot", id: String(s.id), deletedAt: now})),
        ],
    });
    return {deleted: row.name, slotsRemoved: slots.length};
}
