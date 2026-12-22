import { describe, expect, it } from "vitest";
import { makeD1 } from "./d1-shim";
import { pull, push } from "../src/sync";
import { loadData, planView } from "../src/analytics";
import {
    addSlot,
    archiveSlot,
    createDay,
    createExercise,
    deleteDay,
    listExercises,
    reorderDay,
    replaceSlotExercise,
    updateDay,
    updateExercise,
    updateSlot,
} from "../src/planEdits";

const U = "user-1";
const day = { id: "D1", name: "Push", order: 1, updatedAt: 1000 };
const press = {
    id: "E1",
    name: "Chest press",
    equipment: "machine",
    increment: 5,
    perSide: false,
    muscle: "chest",
    category: "push",
    updatedAt: 1000,
};
const fly = {
    id: "E2",
    name: "Cable fly",
    equipment: "cable",
    increment: 5,
    perSide: false,
    muscle: "chest",
    category: "push",
    updatedAt: 1000,
};
const slot = (id: string, exerciseId: string, order: number) => ({
    id,
    dayId: "D1",
    exerciseId,
    order,
    sets: 3,
    repMin: 8,
    repMax: 12,
    notes: "",
    restSeconds: 90,
    archived: false,
    updatedAt: 1000,
});

async function seeded() {
    const db = makeD1();
    await push(db, U, {
        planDays: [day],
        exercises: [press, fly],
        planSlots: [slot("S1", "E1", 1), slot("S2", "E2", 2)],
    });
    return db;
}

const plan = async (db: D1Database) => planView(await loadData(db, U), "UTC");

describe("plan edits", () => {
    it("creates an exercise with an app-style id and its category, without duplicates", async () => {
        const db = await seeded();
        const made = await createExercise(db, U, { name: "Hammer curl", equipment: "dumbbell", muscle: "biceps" });
        expect(made.created).toBe(true);
        expect(made.exerciseId).toMatch(/^[0-9A-F-]{36}$/);
        const list = await listExercises(db, U);
        expect(list.find((e) => e.exerciseId === made.exerciseId)).toMatchObject({ category: "pull", incrementLb: 5 });

        const again = await createExercise(db, U, { name: "hammer CURL", equipment: "cable", muscle: "biceps" });
        expect(again).toMatchObject({ created: false, exerciseId: made.exerciseId });
    });

    it("changing the muscle changes the category, and the phone pulls it", async () => {
        const db = await seeded();
        const before = (await pull(db, U, 0)).cursor;
        await updateExercise(db, U, "e2", { muscle: "rearDelts" });
        const page = await pull(db, U, before);
        expect(page.changes.exercises).toEqual([
            expect.objectContaining({ id: "E2", muscle: "rearDelts", category: "pull" }),
        ]);
    });

    it("stores a machine's starting weight and syncs it", async () => {
        const db = await seeded();
        const before = (await pull(db, U, 0)).cursor;
        await updateExercise(db, U, "E1", { startingWeightLb: 25, incrementLb: 15 });
        const page = await pull(db, U, before);
        expect(page.changes.exercises).toEqual([expect.objectContaining({ id: "E1", baseWeight: 25, increment: 15 })]);
        expect((await plan(db))[0]!.slots[0]).toMatchObject({ startingWeightLb: 25, incrementLb: 15 });
        // Rows pushed by an older app without it still sync.
        await push(db, U, { exercises: [{ ...press, updatedAt: Date.now() + 1000 }] });
        expect((await listExercises(db, U)).find((e) => e.exerciseId === "E1")?.startingWeightLb).toBe(0);
    });

    it("adds a slot at a position and renumbers the day", async () => {
        const db = await seeded();
        const added = await addSlot(db, U, "D1", "E2", {
            sets: 4,
            repMin: 10,
            repMax: 15,
            position: 1,
            supersetGroup: "A",
        });
        expect(added.position).toBe(1);
        const slots = (await plan(db))[0]!.slots;
        expect(slots.map((s) => [s.slotId, s.order])).toEqual([
            [added.slotId, 1],
            ["S1", 2],
            ["S2", 3],
        ]);
        expect(slots[0]).toMatchObject({ target: "4 x 10-15", supersetGroup: "A", restSeconds: 90 });
    });

    it("removing archives the slot and keeps the rest in order", async () => {
        const db = await seeded();
        await archiveSlot(db, U, "S1");
        const slots = (await plan(db))[0]!.slots;
        expect(slots.map((s) => [s.slotId, s.order])).toEqual([["S2", 1]]);
        const page = await pull(db, U, 0);
        expect(page.changes.planSlots?.find((s) => s.id === "S1")).toMatchObject({ archived: true });
    });

    it("replaces an exercise in place and archives the old slot", async () => {
        const db = await seeded();
        const made = await createExercise(db, U, { name: "Incline DB press", equipment: "dumbbell", muscle: "chest" });
        const swap = await replaceSlotExercise(db, U, "S1", made.exerciseId, { repMin: 6, repMax: 10 });
        const slots = (await plan(db))[0]!.slots;
        expect(slots[0]).toMatchObject({
            slotId: swap.slotId,
            order: 1,
            exercise: "Incline DB press",
            target: "3 x 6-10",
        });
        expect(slots.some((s) => s.slotId === "S1")).toBe(false);
    });

    it("updates slot targets and clears a superset", async () => {
        const db = await seeded();
        await updateSlot(db, U, "S2", { supersetGroup: "B", restSeconds: 60 });
        await updateSlot(db, U, "S2", { supersetGroup: null });
        const s2 = (await plan(db))[0]!.slots.find((s) => s.slotId === "S2");
        expect(s2).toMatchObject({ restSeconds: 60, supersetGroup: null });
        await expect(updateSlot(db, U, "S2", { repMin: 15, repMax: 10 })).rejects.toThrow(/repMin/);
    });

    it("reorders a day", async () => {
        const db = await seeded();
        await reorderDay(db, U, "D1", ["S2"]);
        expect((await plan(db))[0]!.slots.map((s) => s.slotId)).toEqual(["S2", "S1"]);
        await expect(reorderDay(db, U, "D1", ["NOPE"])).rejects.toThrow(/slotIds/);
    });

    it("creates, schedules, moves and deletes days", async () => {
        const db = await seeded();
        const legs = await createDay(db, U, { name: "Legs", weekday: 4, time: "06:30", position: 1 });
        let days = await plan(db);
        expect(days.map((d) => d.day)).toEqual(["Legs", "Push"]);
        expect(days[0]).toMatchObject({ scheduledWeekday: 4, scheduledTime: "06:30" });

        await updateDay(db, U, String(legs.dayId), { position: 2, weekday: null, time: null });
        days = await plan(db);
        expect(days.map((d) => d.day)).toEqual(["Push", "Legs"]);
        expect(days[1]).toMatchObject({ scheduledWeekday: null, scheduledTime: undefined });

        const before = (await pull(db, U, 0)).cursor;
        await deleteDay(db, U, "D1");
        const page = await pull(db, U, before);
        expect(page.changes.deletions?.map((d) => `${d.kind}:${d.id}`).sort()).toEqual([
            "planDay:D1",
            "planSlot:S1",
            "planSlot:S2",
        ]);
        expect((await plan(db)).map((d) => [d.day, d.order])).toEqual([["Legs", 1]]);
    });
});
