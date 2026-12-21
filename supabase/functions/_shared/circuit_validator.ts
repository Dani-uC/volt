// Server-side mirror of the Flutter loader's rules (decodeCircuit in
// lib/voltSim/circuit_serializer.dart) plus stricter checks for AI output.
// The Flutter app re-validates everything with the real decodeCircuit before
// touching the board; this copy exists so the Edge Function can feed concrete
// errors back to Gemini and get a corrected circuit (repair loop).
//
// Pure TypeScript, no imports: runs on Deno and on Node (type stripping).

export const CIRCUIT_FORMAT = "voltsim-circuit";
export const CIRCUIT_VERSION = 1;
export const GRID_EXTENT = 200; // CircuitBoard.gridExtent (4000px / 20px)

export type Simulator = "analog" | "digital" | "mixed";

export interface CatalogueEntry {
  type: string;
  /** Pin role names; index == pin index used in wires. */
  pins: string[];
  /** Default params: key -> default value (defines allowed keys + types). */
  params: Record<string, number | boolean | string>;
  ground?: boolean;
  /** Caveat shown to the model (e.g. "static model, does not oscillate"). */
  note?: string;
}

export interface ValidationResult {
  errors: string[];
  warnings: string[];
}

const isObj = (v: unknown): v is Record<string, unknown> =>
  typeof v === "object" && v !== null && !Array.isArray(v);

export function validateCircuit(
  circuit: unknown,
  catalogue: CatalogueEntry[],
  simulator: Simulator,
): ValidationResult {
  const errors: string[] = [];
  const warnings: string[] = [];
  const fail = (m: string) => {
    if (errors.length < 25) errors.push(m);
  };

  if (!isObj(circuit)) {
    return { errors: ["The circuit must be a JSON object."], warnings };
  }
  if (circuit.format !== CIRCUIT_FORMAT) {
    fail(`"format" must be "${CIRCUIT_FORMAT}".`);
  }
  if (circuit.version !== CIRCUIT_VERSION) {
    fail(`"version" must be the integer ${CIRCUIT_VERSION}.`);
  }
  const fileSim = (circuit.simulator as string | undefined) ?? "analog";
  if (simulator === "digital" && circuit.simulator !== "digital") {
    fail(`This is the digital simulator: set "simulator": "digital".`);
  }
  if (simulator === "mixed" && circuit.simulator !== "circuit") {
    fail(`This is the Mixed simulator: set "simulator": "circuit".`);
  }
  if (simulator === "analog" && fileSim !== "analog") {
    fail(`This is the analog simulator: omit "simulator" (or use "analog").`);
  }

  const defs = new Map<string, CatalogueEntry>();
  for (const e of catalogue) defs.set(e.type, e);

  const rawComponents = circuit.components;
  const rawWires = circuit.wires ?? [];
  if (!Array.isArray(rawComponents)) {
    fail(`"components" must be a list.`);
    return { errors, warnings };
  }
  if (!Array.isArray(rawWires)) fail(`"wires" must be a list.`);
  if (rawComponents.length === 0) fail("The circuit has no components.");
  if (rawComponents.length > 150) fail("Too many components (max 150).");

  const byId = new Map<string, { def: CatalogueEntry; label: string }>();
  const labels = new Set<string>();

  rawComponents.forEach((raw, i) => {
    const where = `Component #${i + 1}`;
    if (!isObj(raw)) return fail(`${where} is not an object.`);
    const id = raw.id;
    if (typeof id !== "string" || !/^c\d+$/.test(id)) {
      return fail(`${where}: "id" must look like "c0", "c1", ... (got ${JSON.stringify(id)}).`);
    }
    if (byId.has(id)) return fail(`Duplicate component id "${id}".`);

    const def = typeof raw.type === "string" ? defs.get(raw.type) : undefined;
    if (!def) {
      return fail(
        `"${id}": unknown component type ${JSON.stringify(raw.type)}. ` +
          `Use the exact type names from the catalogue.`,
      );
    }

    const x = raw.x, y = raw.y;
    if (typeof x !== "number" || typeof y !== "number" || !isFinite(x) || !isFinite(y)) {
      fail(`"${id}": x and y must be finite numbers.`);
    } else if (x < -10 || y < -10 || x > GRID_EXTENT + 10 || y > GRID_EXTENT + 10) {
      fail(`"${id}": position is outside the canvas (use 5..190).`);
    }
    const rot = raw.rotation ?? 0;
    if (!Number.isInteger(rot) || (rot as number) < 0 || (rot as number) > 3) {
      fail(`"${id}": rotation must be an integer 0..3.`);
    }

    let label = typeof raw.label === "string" ? raw.label : "";
    if (label.trim() === "" || label !== label.trim()) {
      fail(`"${id}": "label" must be a non-empty string without leading/trailing spaces (e.g. "R1").`);
      label = id;
    } else if (label.length > 32) {
      fail(`"${id}": label is too long.`);
    }
    if (labels.has(label)) fail(`Duplicate label "${label}" (labels must be unique).`);
    labels.add(label);

    const params = raw.params;
    if (params !== undefined && !isObj(params)) {
      fail(`"${id}": "params" must be an object.`);
    } else if (params) {
      for (const [k, v] of Object.entries(params)) {
        if (!(k in def.params)) {
          fail(
            `"${id}" (${def.type}): unknown parameter "${k}". ` +
              `Allowed: ${Object.keys(def.params).join(", ") || "(none)"}.`,
          );
          continue;
        }
        const dv = def.params[k];
        if (typeof dv === "number") {
          if (typeof v !== "number" || !isFinite(v)) {
            fail(`"${id}": parameter "${k}" must be a finite number.`);
          }
        } else if (typeof dv === "boolean") {
          if (typeof v !== "boolean") fail(`"${id}": parameter "${k}" must be true/false.`);
        } else if (typeof dv === "string") {
          if (typeof v !== "string") fail(`"${id}": parameter "${k}" must be a string.`);
        }
      }
    }
    byId.set(id, { def, label });
  });

  // current-controlled sources must name a real component label
  rawComponents.forEach((raw) => {
    if (!isObj(raw) || typeof raw.id !== "string") return;
    const info = byId.get(raw.id);
    if (!info || !("controlLabel" in info.def.params)) return;
    const p = isObj(raw.params) ? raw.params : {};
    const cl = p.controlLabel;
    if (typeof cl !== "string" || !labels.has(cl) || cl === info.label) {
      fail(`"${raw.id}" (${info.def.type}): "controlLabel" must be the label of another component in the circuit.`);
    }
  });

  // ---- wires ----
  const wireIds = new Set<string>();
  const seenPair = new Set<string>();
  const connectedPins = new Set<string>();
  const readEnd = (end: unknown, wid: string): string | null => {
    if (!isObj(end)) {
      fail(`Wire "${wid}" has an invalid end.`);
      return null;
    }
    const comp = typeof end.component === "string" ? byId.get(end.component) : undefined;
    if (!comp) {
      fail(`Wire "${wid}" connects to a missing component ${JSON.stringify(end.component)}.`);
      return null;
    }
    const pin = end.pin;
    if (!Number.isInteger(pin) || (pin as number) < 0 || (pin as number) >= comp.def.pins.length) {
      fail(
        `Wire "${wid}": "${end.component}" (${comp.def.type}) has pins 0..${comp.def.pins.length - 1}, not ${JSON.stringify(pin)}.`,
      );
      return null;
    }
    return `${end.component}:${pin}`;
  };

  if (Array.isArray(rawWires)) {
    if (rawWires.length > 400) fail("Too many wires (max 400).");
    rawWires.forEach((raw, i) => {
      if (!isObj(raw)) return fail(`Wire #${i + 1} is not an object.`);
      const id = raw.id;
      if (typeof id !== "string" || !/^w\d+$/.test(id)) {
        return fail(`Wire #${i + 1}: "id" must look like "w0", "w1", ... .`);
      }
      if (wireIds.has(id)) return fail(`Duplicate wire id "${id}".`);
      wireIds.add(id);
      const a = readEnd(raw.from, id);
      const b = readEnd(raw.to, id);
      if (!a || !b) return;
      if (a === b) return fail(`Wire "${id}" connects a pin to itself.`);
      const key = [a, b].sort().join("|");
      if (seenPair.has(key)) {
        warnings.push(`Wire "${id}" duplicates an existing connection and was ignored.`);
        return;
      }
      seenPair.add(key);
      connectedPins.add(a);
      connectedPins.add(b);
    });
  }

  // ---- semantic warnings (never block loading) ----
  if (errors.length === 0) {
    if (simulator === "analog" || simulator === "mixed") {
      const grounds = [...byId.entries()].filter(([, v]) => v.def.ground);
      if (grounds.length === 0) {
        warnings.push("The circuit has no Ground symbol; the simulator needs a 0 V reference.");
      } else if (!grounds.some(([id]) => connectedPins.has(`${id}:0`))) {
        warnings.push("The Ground symbol is not wired to anything.");
      }
      for (const [id, v] of byId) {
        if (v.def.ground) continue;
        const open = v.def.pins
          .map((role, idx) => ({ role, idx }))
          .filter((p) => !connectedPins.has(`${id}:${p.idx}`));
        if (open.length === v.def.pins.length) {
          warnings.push(`${v.label} (${v.def.type}) is not connected to anything.`);
        } else if (open.length > 0) {
          warnings.push(
            `${v.label}: unconnected pin(s) ${open.map((p) => `${p.idx} (${p.role})`).join(", ")}.`,
          );
        }
      }
    } else {
      for (const [id, v] of byId) {
        const any = v.def.pins.some((_, idx) => connectedPins.has(`${id}:${idx}`));
        if (!any) warnings.push(`${v.label} (${v.def.type}) is not connected to anything.`);
      }
    }
  }

  return { errors, warnings };
}

/**
 * Electrical sanity checks for an ANALOG circuit that already passed
 * [validateCircuit]. These catch circuits that load fine but cannot work:
 * no ground, shorted supplies, LEDs with nothing to limit their current,
 * a transistor base tied straight to a supply, parts left half-connected.
 * Returned as plain sentences the model can act on in a repair round.
 */
export function checkElectrical(
  circuit: unknown,
  catalogue: CatalogueEntry[],
): string[] {
  if (!isObj(circuit) || !Array.isArray(circuit.components)) return [];
  const defs = new Map(catalogue.map((e) => [e.type, e]));
  interface Part { id: string; label: string; def: CatalogueEntry }
  const parts: Part[] = [];
  for (const raw of circuit.components) {
    if (!isObj(raw) || typeof raw.id !== "string") continue;
    const def = defs.get(String(raw.type));
    if (!def) continue;
    parts.push({ id: raw.id, label: String(raw.label ?? raw.id), def });
  }
  const byId = new Map(parts.map((p) => [p.id, p]));

  // nets by union-find over "id:pin"
  const parent = new Map<string, string>();
  const find = (x: string): string => {
    while (parent.get(x) !== x) x = parent.get(x)!;
    return x;
  };
  for (const p of parts) {
    p.def.pins.forEach((_, i) => parent.set(`${p.id}:${i}`, `${p.id}:${i}`));
  }
  const wired = new Set<string>();
  for (const w of Array.isArray(circuit.wires) ? circuit.wires : []) {
    if (!isObj(w) || !isObj(w.from) || !isObj(w.to)) continue;
    const a = `${w.from.component}:${w.from.pin}`;
    const b = `${w.to.component}:${w.to.pin}`;
    if (!parent.has(a) || !parent.has(b) || a === b) continue;
    wired.add(a);
    wired.add(b);
    const ra = find(a), rb = find(b);
    if (ra !== rb) parent.set(ra, rb);
  }
  const net = (p: Part, i: number) => find(`${p.id}:${i}`);

  const roles = (p: Part) => p.def.pins.map((r) => r.toLowerCase());
  const isVSource = (p: Part) =>
    roles(p).join(",") === "+,-" && /voltage|battery/i.test(p.def.type);
  const isDiodeLike = (p: Part) => roles(p).join(",") === "anode,cathode";
  const isLed = (p: Part) => isDiodeLike(p) && /\bled\b/i.test(p.def.type);
  const isBjt = (p: Part) => roles(p).join(",") === "collector,base,emitter";

  const problems: string[] = [];
  const grounds = parts.filter((p) => p.def.ground);
  const groundNets = new Set(grounds.map((g) => net(g, 0)));

  if (grounds.length === 0) {
    problems.push(
      "There is no Ground component. Add one (type \"Ground\") wired to the negative terminal of the main supply: it is the 0 V reference.",
    );
  } else if (!grounds.some((g) => wired.has(`${g.id}:0`))) {
    problems.push("The Ground component is not wired to anything. Wire it to the supply's negative terminal.");
  }

  const sources = parts.filter(isVSource);
  for (const s of sources) {
    if (net(s, 0) === net(s, 1)) {
      problems.push(`${s.label} is short-circuited: its + and - pins are on the same node.`);
    }
  }
  for (let i = 0; i < sources.length; i++) {
    for (let j = i + 1; j < sources.length; j++) {
      const a = sources[i], b = sources[j];
      const na = [net(a, 0), net(a, 1)].sort().join("|");
      const nb = [net(b, 0), net(b, 1)].sort().join("|");
      if (na === nb && net(a, 0) !== net(a, 1)) {
        problems.push(`${a.label} and ${b.label} are wired directly in parallel; the solver cannot handle two ideal sources across the same nodes. Remove one.`);
      }
    }
  }

  // LEDs: is there a path from anode to cathode through only voltage
  // sources and other diodes, i.e. nothing that limits the current?
  const hardEdges = new Map<string, Array<[string, string]>>(); // net -> [part id, other net]
  const addEdge = (p: Part, a: string, b: string) => {
    if (!hardEdges.has(a)) hardEdges.set(a, []);
    if (!hardEdges.has(b)) hardEdges.set(b, []);
    hardEdges.get(a)!.push([p.id, b]);
    hardEdges.get(b)!.push([p.id, a]);
  };
  for (const p of parts) {
    if (isVSource(p) || isDiodeLike(p)) addEdge(p, net(p, 0), net(p, 1));
  }
  // all ground symbols are one node
  const groundList = [...groundNets];
  for (let i = 1; i < groundList.length; i++) {
    const g = byId.get(grounds[0].id)!;
    addEdge(g, groundList[0], groundList[i]);
  }
  const hasSource = sources.length > 0;
  for (const led of parts.filter(isLed)) {
    if (!hasSource) break;
    const start = net(led, 0), goal = net(led, 1);
    if (!wired.has(`${led.id}:0`) || !wired.has(`${led.id}:1`)) continue;
    const seen = new Set([start]);
    const queue = [start];
    let viaSource = false, reached = false;
    const sourceOnPath = new Map<string, boolean>([[start, false]]);
    while (queue.length && !reached) {
      const n = queue.shift()!;
      for (const [pid, m] of hardEdges.get(n) ?? []) {
        if (pid === led.id || seen.has(m)) continue;
        const through = sourceOnPath.get(n)! || isVSource(byId.get(pid)!);
        if (m === goal) {
          reached = true;
          viaSource = through;
          break;
        }
        seen.add(m);
        sourceOnPath.set(m, through);
        queue.push(m);
      }
    }
    if (reached && viaSource) {
      problems.push(`${led.label} is connected straight across the supply with no current-limiting resistor, so it would burn out. Put a resistor in series (e.g. (Vsupply - 2 V) / 0.015 A).`);
    }
  }

  // BJT base tied directly to a supply terminal
  const sourceNets = new Set<string>();
  for (const s of sources) {
    for (const i of [0, 1]) {
      const n = net(s, i);
      if (!groundNets.has(n)) sourceNets.add(n);
    }
  }
  for (const q of parts.filter(isBjt)) {
    if (sourceNets.has(net(q, 1))) {
      problems.push(`${q.label}'s base is wired straight to a voltage source; add a base resistor (typically 1 kΩ-10 kΩ) between them.`);
    }
  }

  // half-connected parts (every pin of a 2- or 3-pin part must be wired)
  for (const p of parts) {
    if (p.def.ground || p.def.pins.length > 3) continue;
    const open = p.def.pins
      .map((role, i) => ({ role, i }))
      .filter(({ i }) => !wired.has(`${p.id}:${i}`));
    if (open.length === p.def.pins.length) {
      problems.push(`${p.label} (${p.def.type}) is not connected to anything: wire it in or remove it.`);
    } else if (open.length > 0) {
      problems.push(
        `${p.label} has unconnected pin(s) ${open.map(({ i, role }) => `${i} (${role})`).join(", ")}: an open pin means no current flows through it.`,
      );
    }
  }
  return problems.slice(0, 15);
}

/** Human-readable catalogue block for the system prompt (compact). */
export function catalogueForPrompt(catalogue: CatalogueEntry[]): string {
  return catalogue
    .map((e) => {
      const pins = e.pins.map((r, i) => `${i}=${r}`).join(", ");
      const params = Object.entries(e.params)
        .map(([k, v]) => `${k}=${typeof v === "string" ? JSON.stringify(v) : v}`)
        .join(", ");
      return `- "${e.type}" | pins: ${pins} | params: ${params || "none"}${e.note ? ` | NOTE: ${e.note}` : ""}`;
    })
    .join("\n");
}

/** Cheap structural check of the catalogue the client sent (untrusted input). */
export function sanitiseCatalogue(raw: unknown): CatalogueEntry[] | null {
  if (!Array.isArray(raw) || raw.length === 0 || raw.length > 300) return null;
  const out: CatalogueEntry[] = [];
  for (const e of raw) {
    if (!isObj(e) || typeof e.type !== "string" || e.type.length > 80) return null;
    if (!Array.isArray(e.pins) || e.pins.length < 1 || e.pins.length > 40) return null;
    if (!e.pins.every((p) => typeof p === "string" && p.length <= 40)) return null;
    const params: Record<string, number | boolean | string> = {};
    if (e.params !== undefined) {
      if (!isObj(e.params)) return null;
      for (const [k, v] of Object.entries(e.params)) {
        if (k.length > 60) return null;
        if (typeof v === "number" || typeof v === "boolean" || typeof v === "string") {
          params[k] = typeof v === "string" ? v.slice(0, 80) : v;
        }
      }
    }
    out.push({
      type: e.type,
      pins: e.pins as string[],
      params,
      ground: e.ground === true,
      note: typeof e.note === "string" ? e.note.slice(0, 200) : undefined,
    });
  }
  return out;
}
