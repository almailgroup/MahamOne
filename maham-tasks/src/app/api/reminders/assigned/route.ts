import { NextResponse, type NextRequest } from "next/server";
import { createClient } from "@supabase/supabase-js";
import { z } from "zod";

import { dispatchForTask } from "@/lib/reminders/dispatch";
import { isSupabaseConfigured, supabaseAnonKey, supabaseUrl } from "@/lib/supabase/env";

/**
 * "Tell the people just assigned, now" for the iPhone app.
 *
 * The website's own task actions do this after an assignment
 * (`notifyAssignees` in lib/data/task-actions.ts). The app writes the
 * assignment straight to the database, whose trigger has already queued the
 * reminders, so without this they waited for the daily run. This sends that
 * one task's queued reminders that are due now, the same way.
 *
 * Asked with the person's own sign-in (a Bearer access token) and only for a
 * task that sign-in can read: the database checks both. It reaches nobody
 * else's reminders, and all it can do is send early what is already due to
 * go. Anything else looks like nothing, as the scheduled route does.
 */

export const dynamic = "force-dynamic";

const request = z.object({ taskId: z.string().uuid() });

function notFound() {
  return NextResponse.json({ error: "Not found" }, { status: 404 });
}

export async function POST(incoming: NextRequest) {
  const token = incoming.headers.get("authorization")?.match(/^Bearer (\S+)$/)?.[1];
  const parsed = request.safeParse(await incoming.json().catch(() => null));
  if (!token || !parsed.success || !isSupabaseConfigured()) return notFound();

  const supabase = createClient(supabaseUrl(), supabaseAnonKey(), {
    auth: { persistSession: false, autoRefreshToken: false },
    // Maham Tasks lives in the tasks schema of Maham One's database.
    db: { schema: "tasks" },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });

  // A token that isn't valid, or a task this person can't see, reads nothing.
  const { data, error } = await supabase
    .from("tasks")
    .select("id")
    .eq("id", parsed.data.taskId)
    .maybeSingle();
  if (error || !data) return notFound();

  // Failures stay in the queue for the scheduler; the assignment is saved either way.
  const tally = await dispatchForTask(data.id);
  return NextResponse.json({ sent: tally?.sent ?? 0 });
}
