import {McpServer} from "@modelcontextprotocol/sdk/server/mcp.js";
import {
    WebStandardStreamableHTTPServerTransport
} from "@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js";
import {z} from "zod";
import {
    healthView,
    loadData,
    planView,
    sessionsView,
    slotHistoryView,
    weeklyReport
} from "./analytics";
import {
    EQUIPMENT,
    MUSCLES,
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
} from "./planEdits";
import type {Env} from "./index";

const INSTRUCTIONS = `Beock is the user's personal strength-training log, synced from their iPhone and Apple Watch.
Data model: a plan of days (e.g. Push, Pull, Legs) holds ordered slots; a slot is one exercise on one day with
its own target sets x rep range, rest time and history (the same exercise can appear on two days with different
rep ranges). Sessions contain per-set weight (lb, per side when perSide is true), reps and rest seconds.
Some older history was imported from a note and has weight but no reps.
Progression rule (double progression): stay at a weight until every set hits the top of the rep range,
then add one increment and drop to the bottom of the range.
Start with get_weekly_report for "how am I doing" questions and get_plan for the current program.

Editing: the plan can be changed with the write tools (exercises, days, slots, muscle groups, order,
supersets, schedule). Ids come from get_plan and list_exercises. Describe the change and get the user's
OK before writing. Reuse an existing exercise (list_exercises) before creating one. To take an exercise
off a day, use remove_exercise_from_day: it archives the slot and keeps its history. Changes sync to the
phone the next time the app syncs (opening it does).`;

const json = (value: unknown) => ({
    content: [{
        type: "text" as const,
        text: JSON.stringify(value, null, 1)
    }]
});

function buildServer(env: Env, userId: string): McpServer {
    const server = new McpServer({name: "beock", version: "0.1.0"}, {instructions: INSTRUCTIONS});
    const tz = env.TIMEZONE || "UTC";

    server.registerTool(
        "get_plan",
        {
            title: "Get training plan",
            description:
                "The current plan: each day with its exercises, target sets x reps, rest, supersets, notes, current working weight, last session and whether the lift is ready to progress.",
            annotations: {readOnlyHint: true},
        },
        async () => json(planView(await loadData(env.DB, userId))),
    );

    server.registerTool(
        "get_weekly_report",
        {
            title: "Weekly report",
            description:
                "Week-by-week adherence (done/skipped per plan day), sets per muscle, strength trend by movement category (push/pull/legs/core, % change in estimated 1RM), lifts ready to progress, untracked accessories and average rest.",
            inputSchema: {
                weeks: z.number().int().min(1).max(26).default(6).describe("Weeks to include, ending this week"),
            },
            annotations: {readOnlyHint: true},
        },
        async ({weeks}) => {
            const account = await env.DB.prepare("SELECT created_at FROM users WHERE id = ?1")
                .bind(userId)
                .first<{ created_at: number }>();
            return json(weeklyReport(await loadData(env.DB, userId), weeks, tz, Date.now(), account?.created_at));
        },
    );

    server.registerTool(
        "get_sessions",
        {
            title: "Get workout sessions",
            description: "Logged sessions with every set (weight, reps, rest) in a date range.",
            inputSchema: {
                from: z.string().optional().describe("Start date YYYY-MM-DD (inclusive). Defaults to 28 days ago."),
                to: z.string().optional().describe("End date YYYY-MM-DD (inclusive). Defaults to today."),
            },
            annotations: {readOnlyHint: true},
        },
        async ({from, to}) => {
            const fromMs = from ? Date.parse(`${from}T00:00:00Z`) - 14 * 3600_000 : Date.now() - 28 * 86400_000;
            const toMs = to ? Date.parse(`${to}T00:00:00Z`) + 38 * 3600_000 : Date.now() + 86400_000;
            if (Number.isNaN(fromMs) || Number.isNaN(toMs)) throw new Error("Dates must be YYYY-MM-DD");
            return json(sessionsView(await loadData(env.DB, userId), fromMs, toMs, tz));
        },
    );

    server.registerTool(
        "get_exercise_history",
        {
            title: "Exercise history",
            description:
                "Full history for slots whose exercise name contains the query (case-insensitive), with estimated 1RM per session. Narrow by day name when the exercise appears on several days.",
            inputSchema: {
                exercise: z.string().min(1).describe("Part of the exercise name, e.g. 'incline' or 'lat pulldown'"),
                day: z.string().optional().describe("Part of the day name, e.g. 'push' or 'upper'"),
            },
            annotations: {readOnlyHint: true},
        },
        async ({
                   exercise,
                   day
               }) => json(slotHistoryView(await loadData(env.DB, userId), exercise, day)),
    );

    server.registerTool(
        "get_health_metrics",
        {
            title: "Health metrics",
            description:
                "Daily Apple Health summaries: bodyMass (lb), restingHeartRate (bpm), heartRateVariability (ms SDNN), steps, activeEnergy (kcal), vo2Max.",
            inputSchema: {
                metrics: z
                    .array(
                        z.enum([
                            "bodyMass",
                            "restingHeartRate",
                            "heartRateVariability",
                            "steps",
                            "activeEnergy",
                            "vo2Max",
                        ]),
                    )
                    .optional()
                    .describe("Metrics to return; all when omitted"),
                days: z.number().int().min(1).max(730).default(30),
            },
            annotations: {readOnlyHint: true},
        },
        async ({metrics, days}) => json(await healthView(env.DB, userId, metrics, days, tz)),
    );

    const slotFields = {
        sets: z.number().int().min(1).max(10).optional(),
        repMin: z.number().int().min(1).max(50).optional(),
        repMax: z.number().int().min(1).max(50).optional(),
        restSeconds: z.number().int().min(0).max(900).optional().describe("Rest after each set"),
        targetWeightLb: z
            .number()
            .min(0)
            .max(2000)
            .optional()
            .describe("Working weight to use next session (per side when perSide)"),
        notes: z.string().max(500).optional(),
        supersetGroup: z
            .string()
            .max(8)
            .nullable()
            .optional()
            .describe("Slots on the same day sharing a label (e.g. 'A') are done as a superset; null or '' removes it"),
    };
    const write = {readOnlyHint: false, destructiveHint: false, openWorldHint: false} as const;
    const equipment = z.enum(EQUIPMENT);
    const muscle = z.enum(MUSCLES).describe("Main muscle. Sets its push/pull/legs/core category.");
    const weekday = z
        .number()
        .int()
        .min(1)
        .max(7)
        .nullable()
        .optional()
        .describe("Scheduled weekday: 1 = Sunday ... 7 = Saturday; null unschedules");
    const time = z.string().nullable().optional().describe("Scheduled time HH:MM (24-hour); null clears");
    const startingWeight = z
        .number()
        .min(0)
        .max(500)
        .optional()
        .describe(
            "Lowest machine setting in lb (weights go start, start + increment, ...); 0 for plates and dumbbells",
        );

    server.registerTool(
        "list_exercises",
        {
            title: "List exercises",
            description:
                "The exercise library: id, name, equipment, main muscle, category, weight increment, starting weight (machine's lowest setting), per-side, and which days use it.",
            annotations: {readOnlyHint: true},
        },
        async () => json(await listExercises(env.DB, userId)),
    );

    server.registerTool(
        "create_exercise",
        {
            title: "Create an exercise",
            description:
                "Adds an exercise to the library (it isn't on any day until add_exercise_to_day). Returns the existing one if the name is taken.",
            inputSchema: {
                name: z.string().min(1).max(80).describe("e.g. 'Incline DB press'"),
                equipment,
                muscle,
                incrementLb: z
                    .number()
                    .min(0.5)
                    .max(50)
                    .optional()
                    .describe("Weight step; defaults to 5 lb (10 for plate-loaded)"),
                startingWeightLb: startingWeight,
                perSide: z.boolean().optional().describe("Weight and reps are per arm or leg"),
            },
            annotations: write,
        },
        async (args) => json(await createExercise(env.DB, userId, args)),
    );

    server.registerTool(
        "update_exercise",
        {
            title: "Update an exercise",
            description:
                "Changes an exercise's name, equipment, muscle group (and so its category), increment, starting weight or per-side. Applies on every day that uses it.",
            inputSchema: {
                exerciseId: z.string(),
                name: z.string().min(1).max(80).optional(),
                equipment: equipment.optional(),
                muscle: muscle.optional(),
                incrementLb: z.number().min(0.5).max(50).optional(),
                startingWeightLb: startingWeight,
                perSide: z.boolean().optional(),
            },
            annotations: {...write, idempotentHint: true},
        },
        async ({
                   exerciseId,
                   ...fields
               }) => json(await updateExercise(env.DB, userId, exerciseId, fields)),
    );

    server.registerTool(
        "add_exercise_to_day",
        {
            title: "Add an exercise to a day",
            description:
                "Puts a library exercise on a plan day with its own targets. Position is 1-based; the end when omitted.",
            inputSchema: {
                dayId: z.string(),
                exerciseId: z.string(),
                ...slotFields,
                sets: z.number().int().min(1).max(10),
                repMin: z.number().int().min(1).max(50),
                repMax: z.number().int().min(1).max(50),
                position: z.number().int().min(1).optional(),
            },
            annotations: write,
        },
        async ({
                   dayId,
                   exerciseId,
                   ...fields
               }) => json(await addSlot(env.DB, userId, dayId, exerciseId, fields)),
    );

    server.registerTool(
        "update_plan_slot",
        {
            title: "Update a plan slot",
            description:
                "Change one slot's targets (slotId from get_plan): sets, rep range, rest, working weight, notes, superset group.",
            inputSchema: {slotId: z.string(), ...slotFields},
            annotations: {...write, idempotentHint: true},
        },
        async ({slotId, ...fields}) => json(await updateSlot(env.DB, userId, slotId, fields)),
    );

    server.registerTool(
        "replace_exercise",
        {
            title: "Replace the exercise in a slot",
            description:
                "Swaps a slot's exercise for another, keeping its place, sets, reps and rest (override any). The old slot is archived with its history.",
            inputSchema: {slotId: z.string(), exerciseId: z.string(), ...slotFields},
            annotations: write,
        },
        async ({slotId, exerciseId, ...fields}) =>
            json(await replaceSlotExercise(env.DB, userId, slotId, exerciseId, fields)),
    );

    server.registerTool(
        "remove_exercise_from_day",
        {
            title: "Remove an exercise from a day",
            description: "Takes a slot off its day. It is archived, not deleted: its logged history is kept.",
            inputSchema: {slotId: z.string()},
            annotations: {...write, idempotentHint: true},
        },
        async ({slotId}) => json(await archiveSlot(env.DB, userId, slotId)),
    );

    server.registerTool(
        "reorder_day",
        {
            title: "Reorder a day",
            description:
                "Sets the order of a day's exercises. List slotIds first to last; any left out keep their order after them.",
            inputSchema: {dayId: z.string(), slotIds: z.array(z.string()).min(1)},
            annotations: {...write, idempotentHint: true},
        },
        async ({dayId, slotIds}) => json(await reorderDay(env.DB, userId, dayId, slotIds)),
    );

    server.registerTool(
        "create_plan_day",
        {
            title: "Create a plan day",
            description:
                "Adds a training day (e.g. 'Legs B'), optionally scheduled. Position is 1-based; the end when omitted.",
            inputSchema: {
                name: z.string().min(1).max(60),
                position: z.number().int().min(1).optional(),
                weekday,
                time,
            },
            annotations: write,
        },
        async (args) => json(await createDay(env.DB, userId, args)),
    );

    server.registerTool(
        "update_plan_day",
        {
            title: "Update a plan day",
            description: "Renames, moves or reschedules a training day.",
            inputSchema: {
                dayId: z.string(),
                name: z.string().min(1).max(60).optional(),
                position: z.number().int().min(1).optional(),
                weekday,
                time,
            },
            annotations: {...write, idempotentHint: true},
        },
        async ({dayId, ...fields}) => json(await updateDay(env.DB, userId, dayId, fields)),
    );

    server.registerTool(
        "delete_plan_day",
        {
            title: "Delete a plan day",
            description:
                "Deletes a day and its slots. Logged workouts stay, but their sets are no longer tied to a planned exercise. Only with the user's explicit OK.",
            inputSchema: {dayId: z.string()},
            annotations: {readOnlyHint: false, destructiveHint: true, openWorldHint: false},
        },
        async ({dayId}) => json(await deleteDay(env.DB, userId, dayId)),
    );

    return server;
}

/** Stateless Streamable HTTP: a fresh server + transport per request, scoped to one user. */
export async function handleMcp(request: Request, env: Env, userId: string): Promise<Response> {
    const server = buildServer(env, userId);
    const transport = new WebStandardStreamableHTTPServerTransport({
        sessionIdGenerator: undefined,
        enableJsonResponse: true,
    });
    await server.connect(transport);
    return transport.handleRequest(request);
}
