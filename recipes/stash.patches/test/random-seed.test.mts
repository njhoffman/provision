import assert from "node:assert/strict";
const mem = new Map<string, string>();
let refuse = false;
(globalThis as any).window = { localStorage: {
  getItem: (k: string) => (mem.has(k) ? mem.get(k)! : null),
  setItem: (k: string, v: string) => { if (refuse) throw new Error("QuotaExceeded"); mem.set(k, v); },
} };
const m = await import("./random-seed.ts");
const a = m.listRandomSeed("SCENES");
assert.ok(a >= 0 && a < 1e8);
assert.equal(m.listRandomSeed("SCENES"), a, "the same order when the list opens again");
const b = m.listRandomSeed("IMAGES");
assert.equal(m.storedRandomSeed("IMAGES"), b, "each list type keeps its own");
m.storeRandomSeed("SCENES", 42);
assert.equal(m.listRandomSeed("SCENES"), 42, "reshuffle's seed is used from then on");
mem.set("stash-random-seed-GALLERIES", "junk");
const g = m.listRandomSeed("GALLERIES");
assert.notEqual(String(g), "NaN"); assert.equal(m.storedRandomSeed("GALLERIES"), g, "a broken value is replaced");
refuse = true;
assert.ok(Number.isInteger(m.listRandomSeed("TAGS")), "a browser that refuses to store still gets a seed");
(globalThis as any).window = { get localStorage() { throw new Error("SecurityError"); } };
assert.ok(Number.isInteger(m.listRandomSeed("TAGS")), "no storage at all still works");
console.log("seed tests: ok");
