import assert from "node:assert/strict";
import test from "node:test";
import { safeToApply } from "./check-plan.mjs";

const plan = (...actions) => ({format_version:"1.2", resource_changes:[{change:{actions}}]});
test("only allows non-destructive complete plans", () => {
  for (const action of ["no-op","read","create","update"]) assert.ok(safeToApply(plan(action)));
  for (const rejected of [{}, plan(), plan("delete"), plan("delete","create"), plan("create","delete"),
                          plan("forget"), {...plan("update"),complete:false}]) {
    assert.equal(safeToApply(rejected),false);
  }
});
