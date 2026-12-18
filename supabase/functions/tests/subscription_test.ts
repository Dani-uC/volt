import { test } from "node:test";
import assert from "node:assert/strict";
import { activePlan, savePlan, userIdsIn } from "../_shared/subscription.ts";

const now = new Date("2026-12-17T00:00:00Z");
const id = "11111111-2222-3333-4444-555555555555";

const subscriber = (expires: string | null, grace: string | null = null) => ({
  subscriber: {
    entitlements: {
      plus: {
        expires_date: expires,
        grace_period_expires_date: grace,
        product_identifier: "volt_plus",
      },
    },
    subscriptions: { volt_plus: { store: "play_store" } },
  },
});

/** Just enough of the Supabase client for savePlan. */
function fakeAdmin(row: unknown, writeError: unknown = null) {
  const calls: [string, unknown?][] = [];
  const admin = {
    from: () => ({
      select: () => ({
        eq: () => ({ maybeSingle: async () => ({ data: row, error: null }) }),
      }),
      upsert: async (v: unknown) => (calls.push(["upsert", v]), { error: writeError }),
      delete: () => ({
        eq: async () => (calls.push(["delete"]), { error: writeError }),
      }),
    }),
  };
  return { admin, calls };
}

test("webhook ids: only Volt users, each once", () => {
  assert.deepEqual(
    userIdsIn({
      app_user_id: id,
      original_app_user_id: "$RCAnonymousID:abc",
      aliases: [id.toUpperCase()],
      transferred_to: ["../../x"],
    }),
    [id],
  );
  assert.deepEqual(userIdsIn(undefined), []);
});

test("active, expired, grace period, lifetime, none", () => {
  assert.deepEqual(activePlan(subscriber("2027-01-17T00:00:00Z"), now), {
    expiresAt: "2027-01-17T00:00:00.000Z",
    productId: "volt_plus",
    source: "play_store",
  });
  assert.equal(activePlan(subscriber("2026-12-16T00:00:00Z"), now), null);
  assert.equal(
    activePlan(subscriber("2026-12-16T00:00:00Z", "2026-12-20T00:00:00Z"), now)?.expiresAt,
    "2026-12-20T00:00:00.000Z",
  );
  assert.equal(activePlan(subscriber(null), now)?.expiresAt, null);
  assert.equal(activePlan({ subscriber: { entitlements: {} } }, now), null);
});

const bought = activePlan(subscriber("2027-01-17T00:00:00Z"), now);

test("a purchase writes the row; a lapsed one removes it", async () => {
  const a = fakeAdmin(null);
  assert.equal(await savePlan(a.admin, id, bought, now), "plus");
  assert.equal(a.calls[0][0], "upsert");

  const b = fakeAdmin({ source: "play_store", expires_at: "2026-12-16T00:00:00Z" });
  assert.equal(await savePlan(b.admin, id, null, now), "free");
  assert.deepEqual(b.calls, [["delete"]]);
});

test("an active manual grant is never touched; an expired one is", async () => {
  const a = fakeAdmin({ source: "manual", expires_at: null });
  assert.equal(await savePlan(a.admin, id, null, now), "plus");
  assert.deepEqual(a.calls, []);

  const b = fakeAdmin({ source: "manual", expires_at: "2026-01-01T00:00:00Z" });
  assert.equal(await savePlan(b.admin, id, null, now), "free");
  assert.deepEqual(b.calls, [["delete"]]);
});

test("database errors are retried, except for a deleted account", async () => {
  await assert.rejects(savePlan(fakeAdmin(null, { message: "down" }).admin, id, bought, now));
  await savePlan(fakeAdmin(null, { code: "23503", message: "fk" }).admin, id, bought, now);
});
