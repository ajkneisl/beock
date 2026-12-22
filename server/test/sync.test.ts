import { describe, expect, it } from "vitest";
import { makeD1 } from "./d1-shim";
import { pull, push } from "../src/sync";
import { loadData, planView, sessionsView, slotHistoryView, weeklyReport } from "../src/analytics";

const U = "user-1";

const day = { id: "D1", name: "Push", order: 1, updatedAt: 1000 };
const exercise = {
    id: "E1",
    name: "Chest press (machine)",
    equipment: "machine",
    increment: 5,
    perSide: false,
    muscle: "chest",
    category: "push",
    updatedAt: 1000,
};
const slot = {
    id: "S1",
    dayId: "D1",
    exerciseId: "E1",
    order: 1,
    sets: 2,
    repMin: 6,
    repMax: 10,
    notes: "",
    restSeconds: 120,
    archived: false,
    updatedAt: 1000,
};
const session = {
    id: "X1",
    dayId: "D1",
    startedAt: Date.parse("2026-12-14T17:00:00Z"),
    endedAt: Date.parse("2026-12-14T18:00:00Z"),
    notes: "",
    updatedAt: 1000,
};
const sets = [1, 2].map((n) => ({
    id: `L${n}`,
    sessionId: "X1",
    slotId: "S1",
    setNumber: n,
    weight: 205,
    reps: 10,
    restSeconds: n === 2 ? 115 : null,
    completedAt: session.startedAt + n * 60000,
    updatedAt: 1000,
}));

describe("sync", () => {
    it("round-trips a push through pull", async () => {
        const db = makeD1();
        const res = await push(db, U, {
            planDays: [day],
            exercises: [exercise],
            planSlots: [slot],
            sessions: [session],
            setLogs: sets,
        });
        expect(res.accepted).toBe(6);
        expect(res.cursor).toBe(6);

        const page = await pull(db, U, 0);
        expect(page.cursor).toBe(6);
        expect(page.hasMore).toBe(false);
        expect(page.changes.planSlots?.[0]).toMatchObject({ id: "S1", archived: false, restSeconds: 120 });
        expect(page.changes.setLogs?.[1]).toMatchObject({ restSeconds: 115 });
        expect(page.changes.setLogs?.[0]?.restSeconds).toBeUndefined();

        const empty = await pull(db, U, 6);
        expect(empty.cursor).toBe(6);
        expect(empty.changes.setLogs).toEqual([]);
    });

    it("last writer wins and stale writes are ignored", async () => {
        const db = makeD1();
        await push(db, U, { planSlots: [{ ...slot, sets: 3, updatedAt: 2000 }] });
        await push(db, U, { planSlots: [{ ...slot, sets: 9, updatedAt: 1500 }] });
        const page = await pull(db, U, 0);
        expect(page.changes.planSlots?.[0]?.sets).toBe(3);
    });

    it("tombstones come back as deletions", async () => {
        const db = makeD1();
        await push(db, U, { setLogs: sets });
        await push(db, U, { deletions: [{ kind: "setLog", id: "L1", deletedAt: 5000 }] });
        const page = await pull(db, U, 2);
        expect(page.changes.deletions).toEqual([{ kind: "setLog", id: "L1", deletedAt: 5000 }]);
    });

    it("rejects malformed rows", async () => {
        const db = makeD1();
        await expect(push(db, U, { setLogs: [{ id: "bad" }] })).rejects.toThrow(/required/);
    });

    it("pages large pulls without skipping rows", async () => {
        const db = makeD1();
        const many = Array.from({ length: 1200 }, (_, i) => ({ ...sets[0]!, id: `M${i}`, setNumber: i }));
        await push(db, U, { setLogs: many, planDays: [day] });
        let cursor = 0;
        const seen = new Set<string>();
        for (let guard = 0; guard < 10; guard++) {
            const page = await pull(db, U, cursor);
            page.changes.setLogs?.forEach((s) => seen.add(String(s.id)));
            page.changes.planDays?.forEach((s) => seen.add(String(s.id)));
            cursor = page.cursor;
            if (!page.hasMore) break;
        }
        expect(seen.size).toBe(1201);
    });
});

describe("analytics", () => {
    it("builds plan and weekly report", async () => {
        const db = makeD1();
        await push(db, U, {
            planDays: [day],
            exercises: [exercise],
            planSlots: [slot],
            sessions: [session],
            setLogs: sets,
        });
        const data = await loadData(db, U);
        const plan = planView(data, "UTC");
        expect(plan[0]?.slots[0]).toMatchObject({
            exercise: "Chest press (machine)",
            currentWeightLb: 205,
            readyToProgress: true,
        });
        const report = weeklyReport(data, 2, "UTC", Date.parse("2026-12-16T12:00:00Z"));
        expect(report.adherence.at(-1)?.days).toEqual({ Push: "done" });
        expect(report.setsPerMuscle.at(-1)?.counts).toEqual({ chest: 2 });
        expect(report.averageRestSecondsLast4Weeks).toBe(115);

        // Joined this week: the week before isn't scored as skipped.
        const joined = weeklyReport(
            data,
            8,
            "UTC",
            Date.parse("2026-12-16T12:00:00Z"),
            Date.parse("2026-12-15T09:00:00Z"),
        );
        expect(joined.adherence.map((w) => w.weekStart)).toEqual(["2026-12-14"]);
        expect(joined.adherenceRules).toContain("2026-12-14");
    });

    it("dates evening workouts by the local day", async () => {
        const db = makeD1();
        // 7 PM on Monday the 14th in Chicago, already the 15th in UTC.
        const evening = { ...session, startedAt: Date.parse("2026-12-15T01:00:00Z") };
        await push(db, U, { planDays: [day], exercises: [exercise], planSlots: [slot], sessions: [evening], setLogs: sets });
        const data = await loadData(db, U);
        const tz = "America/Chicago";
        expect(planView(data, tz)[0]?.slots[0]?.lastSession?.date).toBe("2026-12-14");
        expect(slotHistoryView(data, tz, "chest")[0]?.sessions[0]?.date).toBe("2026-12-14");
        expect(sessionsView(data, "2026-12-14", "2026-12-14", tz)).toHaveLength(1);
        expect(sessionsView(data, "2026-12-15", "2026-12-15", tz)).toHaveLength(0);
    });

    it("isn't ready to progress once the next weight is set in the plan", async () => {
        const db = makeD1();
        const planned = { ...slot, targetWeight: 210, targetWeightSetAt: session.endedAt };
        await push(db, U, { planDays: [day], exercises: [exercise], planSlots: [planned], sessions: [session], setLogs: sets });
        expect(planView(await loadData(db, U), "UTC")[0]?.slots[0]).toMatchObject({
            currentWeightLb: 210,
            readyToProgress: false,
        });
    });
});
