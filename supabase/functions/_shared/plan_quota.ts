// Free / Plus allowances for the VoltSim assistant.
// Monthly counters live in public.volt_ai_usage (bucket 'YYYY-MM').

import { bucketKey, consumeQuota, envInt } from "./quota.ts";

// deno-lint-ignore no-explicit-any
type Admin = any; // supabase-js client (service role)

export type Plan = "free" | "plus";

export interface PlanLimits {
  perDay: number;
  perMonth: number;
  buildsPerMonth: number;
}

export function limitsFor(plan: Plan): PlanLimits {
  return plan === "plus"
    ? {
      perDay: envInt("PLUS_PER_DAY", 30),
      perMonth: envInt("PLUS_PER_MONTH", 200),
      buildsPerMonth: envInt("PLUS_BUILDS_PER_MONTH", 40),
    }
    : {
      perDay: envInt("ASSISTANT_PER_DAY", 5),
      perMonth: envInt("FREE_PER_MONTH", 10),
      buildsPerMonth: envInt("FREE_BUILDS_PER_MONTH", 2),
    };
}

/** Anything that goes wrong while looking up the plan counts as Free. */
export async function planFor(admin: Admin, userId: string, now = new Date()): Promise<Plan> {
  try {
    const { data, error } = await admin.from("volt_plans")
      .select("plan, expires_at").eq("user_id", userId).maybeSingle();
    if (error || !data || data.plan !== "plus") return "free";
    return !data.expires_at || new Date(data.expires_at) > now ? "plus" : "free";
  } catch (_) {
    return "free";
  }
}

// Deliberately narrow: only a clear request to make a circuit is blocked up
// front, so an ordinary question containing "add" or "set" is not.
const BUILD_REQUEST_RE =
  /^\s*(please\s+|pls\s+|(can|could|would) you\s+(please\s+)?|help me\s+)?(build|design|create|make|draw|construct|generate)\b/i;

export function isBuildRequest(intent: string, prompt: string): boolean {
  return intent === "image_to_circuit" || BUILD_REQUEST_RE.test(prompt);
}

const MONTH = "assistant_month";
const BUILDS = "build_month";

export class Allowance {
  private question = false;
  private build = false;

  private admin: Admin;
  private userId: string;
  private limits: PlanLimits;
  private now: Date;

  constructor(admin: Admin, userId: string, limits: PlanLimits, now = new Date()) {
    this.admin = admin;
    this.userId = userId;
    this.limits = limits;
    this.now = now;
  }

  private async take(kind: string, limit: number): Promise<boolean> {
    return !(await consumeQuota(this.admin, this.userId, [{ kind, bucket: "month", limit }]));
  }

  private async giveBack(kind: string): Promise<void> {
    try {
      await this.admin.rpc("volt_ai_refund", {
        p_user: this.userId,
        p_kind: kind,
        p_bucket: bucketKey("month", this.now),
      });
    } catch (_) { /* the user loses one unit at worst */ }
  }

  /** Takes the units up front. Returns what ran out, or null to go ahead. */
  async reserve(wantsBuild: boolean): Promise<"questions" | "builds" | null> {
    if (!(await this.take(MONTH, this.limits.perMonth))) {
      await this.giveBack(MONTH); // refused attempts must not count
      return "questions";
    }
    this.question = true;
    if (wantsBuild) {
      if (!(await this.take(BUILDS, this.limits.buildsPerMonth))) {
        await this.giveBack(BUILDS);
        await this.refund();
        return "builds";
      }
      this.build = true;
    }
    return null;
  }

  /** The request failed: the user pays nothing from their allowance. */
  async refund(): Promise<void> {
    if (this.question) await this.giveBack(MONTH);
    if (this.build) await this.giveBack(BUILDS);
    this.question = this.build = false;
  }

  /** The request worked: count a build only if a circuit was really returned. */
  async settle(builtCircuit: boolean): Promise<void> {
    if (this.build && !builtCircuit) await this.giveBack(BUILDS);
    else if (!this.build && builtCircuit) await this.take(BUILDS, this.limits.buildsPerMonth);
    this.question = this.build = false;
  }
}
