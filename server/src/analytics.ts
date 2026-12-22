// Read models for the MCP tools. Data is personal-scale (thousands of sets), so it's loaded whole
// and shaped in memory rather than with clever SQL.

export interface Exercise {
    id: string;
    name: string;
    equipment: string;
    increment: number;
    per_side: number;
    base_weight: number | null;
    muscle: string;
    category: string;
}

export interface Day {
    id: string;
    name: string;
    ord: number;
    weekday: number | null;
    minute_of_day: number | null;
}

export interface Slot {
    id: string;
    day_id: string | null;
    exercise_id: string | null;
    ord: number;
    sets: number;
    rep_min: number;
    rep_max: number;
    notes: string;
    rest_seconds: number;
    superset_group: string | null;
    archived: number;
    target_weight: number | null;
    target_weight_set_at: number | null;
    updated_at: number;
}

export interface Session {
    id: string;
    day_id: string | null;
    started_at: number;
    ended_at: number | null;
    notes: string;
}

export interface SetLog {
    id: string;
    session_id: string | null;
    slot_id: string | null;
    set_number: number;
    weight: number;
    reps: number | null;
    rest_seconds: number | null;
    completed_at: number;
}

export interface Data {
    exercises: Map<string, Exercise>;
    days: Day[];
    slots: Slot[];
    sessions: Session[];
    sets: SetLog[];
}

export async function loadData(db: D1Database, userId: string): Promise<Data> {
    const [ex, days, slots, sessions, sets] = await db.batch([
        db.prepare("SELECT * FROM exercises WHERE user_id = ?1 AND deleted = 0").bind(userId),
        db.prepare("SELECT * FROM plan_days WHERE user_id = ?1 AND deleted = 0 ORDER BY ord").bind(userId),
        db.prepare("SELECT * FROM plan_slots WHERE user_id = ?1 AND deleted = 0 ORDER BY ord").bind(userId),
        db.prepare("SELECT * FROM sessions WHERE user_id = ?1 AND deleted = 0 ORDER BY started_at").bind(userId),
        db.prepare("SELECT * FROM set_logs WHERE user_id = ?1 AND deleted = 0 ORDER BY completed_at").bind(userId),
    ]);
    return {
        exercises: new Map(((ex!.results ?? []) as unknown as Exercise[]).map((e) => [e.id, e])),
        days: (days!.results ?? []) as unknown as Day[],
        slots: (slots!.results ?? []) as unknown as Slot[],
        sessions: (sessions!.results ?? []) as unknown as Session[],
        sets: (sets!.results ?? []) as unknown as SetLog[],
    };
}

// MARK: Dates

/** "YYYY-MM-DD" for an instant in the given IANA zone. */
export function localDay(ms: number, timeZone: string): string {
    return new Intl.DateTimeFormat("en-CA", {
        timeZone,
        year: "numeric",
        month: "2-digit",
        day: "2-digit"
    }).format(
        new Date(ms),
    );
}

/** Monday ("YYYY-MM-DD") of the week containing a local day. */
export function weekStartOf(day: string): string {
    const d = new Date(`${day}T00:00:00Z`);
    const offset = (d.getUTCDay() + 6) % 7;
    d.setUTCDate(d.getUTCDate() - offset);
    return d.toISOString().slice(0, 10);
}

export function addDays(day: string, n: number): string {
    const d = new Date(`${day}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
}

// MARK: Lifting math

export const e1rm = (weight: number, reps: number) => (reps <= 1 ? weight : weight * (1 + reps / 30));

export function slotName(data: Data, slot: Slot | undefined): string {
    return (slot && slot.exercise_id && data.exercises.get(slot.exercise_id)?.name) || "Unknown exercise";
}

export function muscleOf(data: Data, slot: Slot | undefined): string {
    return (slot && slot.exercise_id && data.exercises.get(slot.exercise_id)?.muscle) || "unknown";
}

export function categoryOf(data: Data, slot: Slot | undefined): string {
    return (slot && slot.exercise_id && data.exercises.get(slot.exercise_id)?.category) || "unknown";
}

interface SlotSession {
    session: Session;
    sets: SetLog[];
}

export function historyFor(data: Data, slotId: string): SlotSession[] {
    const bySession = new Map<string, SetLog[]>();
    for (const s of data.sets) {
        if (s.slot_id !== slotId || !s.session_id) continue;
        (bySession.get(s.session_id) ?? bySession.set(s.session_id, []).get(s.session_id)!).push(s);
    }
    return data.sessions
        .filter((s) => bySession.has(s.id))
        .map((session) => ({
            session,
            sets: bySession.get(session.id)!.sort((a, b) => a.set_number - b.set_number)
        }));
}

export function currentWeight(slot: Slot, history: SlotSession[]): number | null {
    const last = history.at(-1)?.sets;
    const lastSet = last?.at(-1);
    if (slot.target_weight != null && slot.target_weight_set_at != null) {
        if (!lastSet || slot.target_weight_set_at > lastSet.completed_at) return slot.target_weight;
    }
    return last ? Math.max(...last.map((s) => s.weight)) : slot.target_weight;
}

/** The last session topped the rep range, and the plan doesn't already have a new weight set since. */
export function readyToProgress(slot: Slot, history: SlotSession[]): boolean {
    const last = history.at(-1)?.sets ?? [];
    if (last.length && slot.target_weight != null && (slot.target_weight_set_at ?? 0) > last.at(-1)!.completed_at) {
        if (slot.target_weight !== Math.max(...last.map((s) => s.weight))) return false;
    }
    return last.length >= slot.sets && last.every((s) => s.reps != null && s.reps >= slot.rep_max);
}

function bestE1rm(slot: Slot, sets: SetLog[]): number {
    return Math.max(...sets.map((s) => e1rm(s.weight, s.reps ?? slot.rep_min)));
}

// MARK: Views

export function planView(data: Data, timeZone: string) {
    return data.days.map((day) => ({
        dayId: day.id,
        day: day.name,
        order: day.ord,
        scheduledWeekday: day.weekday,
        scheduledTime:
            day.minute_of_day == null
                ? undefined
                : `${String(Math.floor(day.minute_of_day / 60)).padStart(2, "0")}:${String(day.minute_of_day % 60).padStart(2, "0")}`,
        slots: data.slots
            .filter((s) => s.day_id === day.id && !s.archived)
            .map((slot) => {
                const history = historyFor(data, slot.id);
                const ex = slot.exercise_id ? data.exercises.get(slot.exercise_id) : undefined;
                const last = history.at(-1);
                return {
                    slotId: slot.id,
                    order: slot.ord,
                    exerciseId: slot.exercise_id,
                    exercise: ex?.name ?? "Unknown",
                    muscle: ex?.muscle,
                    equipment: ex?.equipment,
                    incrementLb: ex?.increment,
                    startingWeightLb: ex?.base_weight || undefined,
                    perSide: Boolean(ex?.per_side),
                    target: `${slot.sets} x ${slot.rep_min === slot.rep_max ? slot.rep_min : `${slot.rep_min}-${slot.rep_max}`}`,
                    restSeconds: slot.rest_seconds,
                    supersetGroup: slot.superset_group,
                    notes: slot.notes || undefined,
                    currentWeightLb: currentWeight(slot, history),
                    lastSession: last
                        ? {
                            date: localDay(last.session.started_at, timeZone),
                            sets: last.sets.map((s) => `${s.weight}x${s.reps ?? "?"}`),
                        }
                        : null,
                    readyToProgress: readyToProgress(slot, history),
                };
            }),
    }));
}

/** Sessions from one local day through another ("YYYY-MM-DD", both included). */
export function sessionsView(data: Data, from: string, to: string, timeZone: string) {
    const slots = new Map(data.slots.map((s) => [s.id, s]));
    return data.sessions
        .map((session) => ({session, date: localDay(session.started_at, timeZone)}))
        .filter(({date}) => date >= from && date <= to)
        .map(({session, date}) => {
            const sets = data.sets.filter((s) => s.session_id === session.id);
            const grouped = new Map<string, SetLog[]>();
            for (const s of sets) {
                const key = s.slot_id ?? "unknown";
                (grouped.get(key) ?? grouped.set(key, []).get(key)!).push(s);
            }
            return {
                sessionId: session.id,
                date,
                day: data.days.find((d) => d.id === session.day_id)?.name ?? "Unplanned",
                durationMinutes: session.ended_at ? Math.round((session.ended_at - session.started_at) / 60000) : null,
                notes: session.notes || undefined,
                exercises: [...grouped].map(([slotId, list]) => ({
                    exercise: slotName(data, slots.get(slotId)),
                    sets: list
                        .sort((a, b) => a.set_number - b.set_number)
                        .map((s) => ({
                            weightLb: s.weight,
                            reps: s.reps,
                            restSeconds: s.rest_seconds
                        })),
                })),
            };
        });
}

export function slotHistoryView(data: Data, timeZone: string, query: string, dayQuery?: string) {
    const q = query.toLowerCase();
    const matches = data.slots.filter((slot) => {
        const name = slotName(data, slot).toLowerCase();
        const day = data.days.find((d) => d.id === slot.day_id)?.name.toLowerCase() ?? "";
        return name.includes(q) && (!dayQuery || day.includes(dayQuery.toLowerCase()));
    });
    return matches.map((slot) => {
        const history = historyFor(data, slot.id);
        return {
            slotId: slot.id,
            exercise: slotName(data, slot),
            day: data.days.find((d) => d.id === slot.day_id)?.name,
            archived: Boolean(slot.archived),
            target: `${slot.sets} x ${slot.rep_min}-${slot.rep_max}`,
            currentWeightLb: currentWeight(slot, history),
            readyToProgress: readyToProgress(slot, history),
            sessions: history.map(({session, sets}) => ({
                date: localDay(session.started_at, timeZone),
                sets: sets.map((s) => ({weightLb: s.weight, reps: s.reps})),
                estimated1RM: Math.round(bestE1rm(slot, sets)),
            })),
        };
    });
}

/**
 * `countingSince` (epoch ms, the account's creation) is where adherence starts: weeks before
 * the account existed aren't reported as skipped, since nothing could be logged then.
 */
export function weeklyReport(data: Data, weeks: number, timeZone: string, now = Date.now(), countingSince?: number) {
    const today = localDay(now, timeZone);
    const thisWeek = weekStartOf(today);
    const firstWeek = countingSince == null ? null : weekStartOf(localDay(countingSince, timeZone));
    const starts = Array.from({length: weeks}, (_, i) => addDays(thisWeek, -7 * (weeks - 1 - i)));
    const counted = firstWeek == null ? starts : starts.filter((week) => week >= firstWeek);
    const slots = new Map(data.slots.map((s) => [s.id, s]));
    const sessionWeek = new Map(data.sessions.map((s) => [s.id, weekStartOf(localDay(s.started_at, timeZone))]));

    const adherence = counted.map((week) => {
        const inWeek = data.sessions.filter((s) => sessionWeek.get(s.id) === week);
        return {
            weekStart: week,
            days: Object.fromEntries(
                data.days.map((d) => [
                    d.name,
                    inWeek.some((s) => s.day_id === d.id) ? "done" : week === thisWeek ? "pending" : "skipped",
                ]),
            ),
        };
    });

    const setsPerMuscle = starts.map((week) => {
        const counts: Record<string, number> = {};
        for (const set of data.sets) {
            if (!set.session_id || sessionWeek.get(set.session_id) !== week) continue;
            const m = muscleOf(data, slots.get(set.slot_id ?? ""));
            counts[m] = (counts[m] ?? 0) + 1;
        }
        return {weekStart: week, counts};
    });

    // Average % change of est. 1RM vs. each slot's first session, by movement category, as of each week.
    const histories = new Map(data.slots.map((s) => [s.id, historyFor(data, s.id)]));
    const strengthTrend = starts.map((week) => {
        const end = addDays(week, 7);
        const byCat: Record<string, number[]> = {};
        for (const slot of data.slots) {
            const h = histories.get(slot.id)!;
            if (h.length === 0) continue;
            const base = bestE1rm(slot, h[0]!.sets);
            const upTo = h.filter((x) => localDay(x.session.started_at, timeZone) < end).at(-1);
            if (!upTo || base <= 0) continue;
            (byCat[categoryOf(data, slot)] ??= []).push(bestE1rm(slot, upTo.sets) / base - 1);
        }
        return {
            weekStart: week,
            percentChange: Object.fromEntries(
                Object.entries(byCat).map(([cat, v]) => [
                    cat,
                    Math.round((v.reduce((a, b) => a + b, 0) / v.length) * 1000) / 10,
                ]),
            ),
        };
    });

    const cutoff = now - 21 * 86400_000;
    const staleAccessories = data.slots
        .filter((slot) => !slot.archived)
        .filter((slot) => data.sessions.some((s) => s.day_id === slot.day_id && s.started_at >= cutoff))
        .filter((slot) => (histories.get(slot.id)!.at(-1)?.session.started_at ?? 0) < cutoff)
        .map((slot) => ({
            exercise: slotName(data, slot),
            day: data.days.find((d) => d.id === slot.day_id)?.name
        }));

    const rests = data.sets.filter((s) => s.rest_seconds != null && s.completed_at >= now - 28 * 86400_000);
    const averageRestSeconds = rests.length
        ? Math.round(rests.reduce((a, s) => a + (s.rest_seconds ?? 0), 0) / rests.length)
        : null;

    return {
        timeZone,
        adherenceRules:
            (firstWeek
                ? `Counted from the week the account was created (${firstWeek}); earlier weeks aren't scored. `
                : "") +
            "A plan day is done if a session for that day was logged in the week, skipped if the week ended without one, pending in the current week.",
        adherence,
        setsPerMuscle,
        strengthTrend,
        readyToProgress: data.slots
            .filter((s) => !s.archived && readyToProgress(s, histories.get(s.id)!))
            .map((s) => ({
                exercise: slotName(data, s),
                day: data.days.find((d) => d.id === s.day_id)?.name
            })),
        staleAccessories,
        averageRestSecondsLast4Weeks: averageRestSeconds,
    };
}

export async function healthView(
    db: D1Database,
    userId: string,
    metrics: string[] | undefined,
    days: number,
    timeZone: string,
) {
    const from = addDays(localDay(Date.now(), timeZone), -days);
    const base = "SELECT metric, day, value FROM health_daily WHERE user_id = ?1 AND deleted = 0 AND day >= ?2";
    const stmt = metrics?.length
        ? db
            .prepare(`${base} AND metric IN (${metrics.map((_, i) => `?${i + 3}`).join(",")}) ORDER BY day`)
            .bind(userId, from, ...metrics)
        : db.prepare(`${base} ORDER BY day`).bind(userId, from);
    const {results} = await stmt.all<{ metric: string; day: string; value: number }>();
    const out: Record<string, { day: string; value: number }[]> = {};
    for (const r of results) (out[r.metric] ??= []).push({
        day: r.day,
        value: Math.round(r.value * 10) / 10
    });
    return out;
}
