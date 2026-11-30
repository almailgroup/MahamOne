/**
 * The iPhone app's "tell the people just assigned, now": only with a sign-in,
 * only for a task that sign-in can read, and then exactly the website's own
 * assignment path (dispatchForTask).
 */

import { beforeEach, describe, expect, test, vi } from "vitest";

const dispatchForTask = vi.fn<(taskId: string) => Promise<{ sent: number } | null>>();
vi.mock("@/lib/reminders/dispatch", () => ({ dispatchForTask: (id: string) => dispatchForTask(id) }));

/** The task ids the signed-in person can read, and the token they hold. */
let readable: string[];
let validToken: string;
let seenHeaders: Record<string, string> | undefined;

vi.mock("@supabase/supabase-js", () => ({
  createClient: (_url: string, _key: string, options: { global?: { headers?: Record<string, string> } }) => {
    seenHeaders = options.global?.headers;
    const authorised = seenHeaders?.Authorization === `Bearer ${validToken}`;
    return {
      from: () => ({
        select: () => ({
          eq: (_column: string, id: string) => ({
            maybeSingle: async () =>
              authorised
                ? { data: readable.includes(id) ? { id } : null, error: null }
                : { data: null, error: { message: "JWT expired" } },
          }),
        }),
      }),
    };
  },
}));

process.env.NEXT_PUBLIC_SUPABASE_URL = "https://example.supabase.co";
process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY = "anon";

const { POST } = await import("@/app/api/reminders/assigned/route");

const TASK = "8c5b3a40-1d2e-4f6a-9b7c-0d1e2f3a4b5c";

function call(body: unknown, token?: string) {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (token) headers.authorization = `Bearer ${token}`;
  return POST(
    new Request("https://tasks.example.com/api/reminders/assigned", {
      method: "POST",
      headers,
      body: typeof body === "string" ? body : JSON.stringify(body),
    }) as never,
  );
}

beforeEach(() => {
  dispatchForTask.mockReset();
  dispatchForTask.mockResolvedValue({ sent: 2 });
  readable = [TASK];
  validToken = "good-token";
  seenHeaders = undefined;
});

describe("POST /api/reminders/assigned", () => {
  test("sends the task's queued reminders for a signed-in person who can read it", async () => {
    const response = await call({ taskId: TASK }, "good-token");
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ sent: 2 });
    expect(dispatchForTask).toHaveBeenCalledWith(TASK);
    // The database is asked as that person, not as the server.
    expect(seenHeaders?.Authorization).toBe("Bearer good-token");
  });

  test("without a sign-in it looks like nothing and sends nothing", async () => {
    const response = await call({ taskId: TASK });
    expect(response.status).toBe(404);
    expect(dispatchForTask).not.toHaveBeenCalled();
  });

  test("a token the database refuses sends nothing", async () => {
    const response = await call({ taskId: TASK }, "stale-token");
    expect(response.status).toBe(404);
    expect(dispatchForTask).not.toHaveBeenCalled();
  });

  test("a task the person can't read sends nothing", async () => {
    readable = [];
    const response = await call({ taskId: TASK }, "good-token");
    expect(response.status).toBe(404);
    expect(dispatchForTask).not.toHaveBeenCalled();
  });

  test("anything but a task id is refused", async () => {
    expect((await call({ taskId: "not-a-uuid" }, "good-token")).status).toBe(404);
    expect((await call("not json", "good-token")).status).toBe(404);
    expect(dispatchForTask).not.toHaveBeenCalled();
  });

  test("nothing to send still answers", async () => {
    dispatchForTask.mockResolvedValue(null);
    const response = await call({ taskId: TASK }, "good-token");
    expect(await response.json()).toEqual({ sent: 0 });
  });
});
