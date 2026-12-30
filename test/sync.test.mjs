import assert from "node:assert/strict";
import { test } from "node:test";

import { compare, merge, signature, updateBase } from "../extension/merge.js";

const mapping = (action, hold = "repeat") => ({
  action,
  hold,
  alternate: null,
  doubleAction: null,
});
const controller = (plus = "right", label = "Left grip") => ({
  label,
  plus: mapping(plus),
  minus: mapping("left"),
  combo: null,
});
const profile = (id, name, ...controllers) => ({
  id,
  name,
  controllers: controllers.length ? controllers : [controller()],
});
const statuses = (rows) => rows.map((r) => r.status);
const run = (local, remote, choices, base, active = local[0].id) =>
  merge({
    local,
    remote,
    rows: compare(local, remote, base),
    choices,
    active,
    newId: () => "copy",
  });

test("labels and padded default controllers are not differences", () => {
  const local = [profile("a", "TV", controller("next", "Mine"))];
  const remote = [
    profile(
      "a",
      "TV",
      controller("next", "Theirs"),
      controller("right", "Spare"),
    ),
  ];
  assert.deepEqual(statuses(compare(local, remote)), ["same"]);
});

test("an Android profile with no controllers matches Chrome's default", () => {
  const empty = { id: "a", name: "TV", controllers: [] };
  assert.deepEqual(statuses(compare([profile("a", "TV")], [empty])), ["same"]);
  const added = run([profile("b", "Other")], [empty], { a: "pull" });
  assert.equal(added.local[1].controllers.length, 1);
});

test("the ledger separates edits, deletions and new profiles", () => {
  const old = profile("a", "TV");
  const gone = profile("b", "Gone");
  const base = updateBase([old, gone], [old, gone]);
  const renamed = { ...old, name: "Telly" };
  assert.deepEqual(statuses(compare([renamed, gone], [old], base)), [
    "chromeChanged",
    "androidDeleted",
  ]);
  const edited = profile("b", "Gone", controller("next"));
  assert.deepEqual(statuses(compare([old, edited], [old], base)), [
    "same",
    "editedAndroidDeleted",
  ]);
  assert.deepEqual(
    statuses(compare([old], [{ ...old, name: "Other" }, gone], base)),
    ["androidChanged", "chromeDeleted"],
  );
});

test("a skipped difference keeps its base across another sync", () => {
  const old = profile("a", "TV");
  const base = updateBase([old], [old]);
  const changed = profile("a", "TV", controller("next"));
  const after = updateBase([changed], [old], base);
  assert.deepEqual(statuses(compare([changed], [old], after)), [
    "chromeChanged",
  ]);
});

test("deleting requires a reported loss and never empties a side", () => {
  const a = profile("a", "A");
  const b = profile("b", "B");
  const base = updateBase([a, b], [a, b]);
  const result = run([a, b], [a], { b: "pull" }, base, "b");
  assert.deepEqual(result.local, [a]);
  assert.equal(result.active, "a");
  assert.equal(result.losses.length, 1);
  assert.throws(() => run([b], [a], { b: "pull" }, base), /at least one/);
});

test("same-named twins link on Android's id and Chrome stays active", () => {
  const result = run([profile("c", "Default")], [profile("r", "Default")], {
    c: "link",
  });
  assert.equal(result.local[0].id, "r");
  assert.equal(result.active, "r");
  assert.equal(result.androidChanged, false);
});

test("keeping both renames Android's version and leaves both sides equal", () => {
  for (const id of ["c", "r"]) {
    const local = [profile(id === "c" ? "c" : "r", "TV", controller("next"))];
    const remote = [profile("r", "TV", controller("stop", "Phone grip"))];
    const result = run(local, remote, { [local[0].id]: "both" });
    assert.deepEqual(
      result.local.map(signature).sort(),
      result.remote.map(signature).sort(),
    );
    assert.deepEqual(
      result.local.map((p) => p.id).sort(),
      result.remote.map((p) => p.id).sort(),
    );
    assert.equal(new Set(result.remote.map((p) => p.id)).size, 2);
  }
});

test("copying keeps the destination's labels", () => {
  const result = run(
    [profile("a", "TV", controller("next", "Chrome grip"))],
    [profile("a", "TV", controller("stop", "Phone grip"))],
    { a: "push" },
  );
  assert.equal(result.remote[0].controllers[0].label, "Phone grip");
  assert.equal(result.remote[0].controllers[0].plus.action, "next");
});

test("dropping a customised second controller is reported as a loss", () => {
  const result = run(
    [profile("a", "TV")],
    [profile("a", "TV", controller(), controller("stop"))],
    { a: "push" },
  );
  assert.equal(result.losses.length, 1);
  assert.equal(result.remote[0].controllers.length, 2);
});

test("unsupported actions and extra controllers are refused", () => {
  const plain = profile("a", "TV");
  assert.throws(
    () => run([profile("a", "TV", controller("mute"))], [plain], { a: "push" }),
    /mute.*Android/,
  );
  assert.throws(
    () => run([plain], [profile("a", "TV", controller("back"))], { a: "pull" }),
    /back.*Chrome/,
  );
  const three = profile(
    "a",
    "TV",
    controller(),
    controller(),
    controller("next"),
  );
  assert.throws(() => run([plain], [three], { a: "pull" }), /3 controllers/);
  assert.throws(() => run([plain], [three], { a: "push" }), /3 controllers/);
});

test("a rename cannot create duplicate names, but a swap is allowed", () => {
  const a = profile("a", "A");
  const b = profile("b", "B", controller("next"));
  const swapped = [
    { ...a, name: "B" },
    { ...b, name: "A" },
  ];
  assert.equal(
    run(swapped, [a, b], { a: "push", b: "push" }).remote[0].name,
    "B",
  );
  assert.throws(() => run(swapped, [a, b], { a: "push" }), /Two profiles/);
});
