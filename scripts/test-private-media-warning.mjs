// D-19 private-media warning: pure-helper unit tests plus static wiring checks. Reads source only: no database, no network, no writes.
// Not covered here (open owner decisions): contributor draft saves (D-21), version-tied acknowledgement (D-22), audit logging (D-23).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  collectMediaReferences,
  privateMediaAckToken,
  needsPrivateMediaAcknowledgement,
  isAcknowledged,
  findPrivateMediaReferences,
  buildPrivateMediaWarning,
  PRIVATE_MEDIA_CHECK_FAILED_MESSAGE,
  PRIVATE_MEDIA_LOOKUP_CHUNK,
} from "../src/lib/admin/private-media-warning.ts";

const A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const C = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const D = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";

// ---- reference collection: cover, image, gallery, video media and video thumbnail
const body = {
  version: 1,
  blocks: [
    { type: "image", mediaId: A },
    { type: "gallery", mediaIds: [B, C, A] },
    { type: "video", mediaId: null, thumbnailMediaId: D, url: "https://youtu.be/x" },
    { type: "paragraph", text: "no media here" },
    null,
    "junk",
  ],
};
const refs = collectMediaReferences(B, body);
assert.deepEqual(
  refs.map((r) => r.id).sort(),
  [A, B, C, D].sort(),
  "cover + image + gallery + video thumbnail are all collected, each id once"
);
assert.equal(refs.find((r) => r.id === B).label, "cover image", "first use wins (the cover is checked first)");
assert.equal(refs.find((r) => r.id === A).label, "image block");
assert.equal(refs.find((r) => r.id === C).label, "gallery");
assert.equal(refs.find((r) => r.id === D).label, "video thumbnail");
assert.deepEqual(collectMediaReferences(null, null), []);
assert.deepEqual(collectMediaReferences(undefined, { blocks: "nope" }), []);
assert.deepEqual(collectMediaReferences("not-a-uuid", { blocks: [{ type: "image", mediaId: "also-not" }] }), [], "non-uuid values are ignored");

// ---- which actions the warning covers (publish, schedule, save of already-live content); contributor draft saves are NOT covered (D-21 open)
assert.equal(needsPrivateMediaAcknowledgement("publish", "draft"), true);
assert.equal(needsPrivateMediaAcknowledgement("schedule", "draft"), true);
assert.equal(needsPrivateMediaAcknowledgement("save-draft", "published"), true);
assert.equal(needsPrivateMediaAcknowledgement("save-draft", "scheduled"), true);
assert.equal(needsPrivateMediaAcknowledgement("save-draft", "draft"), false);
assert.equal(needsPrivateMediaAcknowledgement("save-draft", "review"), false);
assert.equal(needsPrivateMediaAcknowledgement("save-draft", null), false);
assert.equal(needsPrivateMediaAcknowledgement("unpublish", "published"), false);
assert.equal(needsPrivateMediaAcknowledgement("archive", "published"), false);
assert.equal(needsPrivateMediaAcknowledgement("submit-for-review", "draft"), false);

// ---- acknowledgement is tied to exactly the private set referenced now
const items = [{ id: C }, { id: A }, { id: A }];
assert.equal(privateMediaAckToken(items), `${A},${C}`, "sorted, de-duplicated");
assert.equal(isAcknowledged([], undefined), true, "no private media: nothing to acknowledge");
assert.equal(isAcknowledged(items, `${A},${C}`), true);
assert.equal(isAcknowledged(items, undefined), false);
assert.equal(isAcknowledged(items, ""), false);
assert.equal(isAcknowledged(items, A), false, "an acknowledgement of a smaller set does not cover a larger one");
assert.equal(isAcknowledged(items, `${A},${B},${C}`), false, "a different set is not an acknowledgement");

// ---- the lookup: runs through the caller's client, asks only for private rows, and fails CLOSED on a lookup error (never silently skips the warning)
const calls = [];
const fakeClient = (result) => ({
  from(table) {
    calls.push(["from", table]);
    const q = {
      select(cols) { calls.push(["select", cols]); return q; },
      in(col, ids) { calls.push(["in", col, ids]); return q; },
      eq(col, val) { calls.push(["eq", col, val]); return Promise.resolve(result); },
    };
    return q;
  },
});
const found = await findPrivateMediaReferences(fakeClient({ data: [{ id: A, original_filename: "a.jpg", bucket: "private" }], error: null }), [{ id: A, label: "image block" }, { id: B, label: "gallery" }]);
assert.deepEqual(found, [{ id: A, filename: "a.jpg", label: "image block" }]);
assert.deepEqual(calls.find((c) => c[0] === "eq"), ["eq", "bucket", "private"], "only private rows are requested");
assert.deepEqual(calls.find((c) => c[0] === "in")[2], [A, B]);
const origError = console.error;
console.error = () => {};
assert.equal(await findPrivateMediaReferences(fakeClient({ data: null, error: { message: "boom" } }), [{ id: A, label: "x" }]), null, "a lookup failure is signalled (null), never reported as 'nothing private'");
const failed = await buildPrivateMediaWarning(fakeClient({ data: null, error: { message: "boom" } }), A, null);
assert.deepEqual(failed, { ok: false }, "a failed check is not a pass: no warning object, ok=false");
console.error = origError;
assert.deepEqual(await findPrivateMediaReferences(fakeClient({ data: [], error: null }), []), [], "no references: no query result needed");
// success paths keep the approved non-blocking behaviour
assert.deepEqual(await buildPrivateMediaWarning(fakeClient({ data: [], error: null }), A, null), { ok: true, warning: null }, "lookup succeeded, nothing private: no warning");
const okWarn = await buildPrivateMediaWarning(fakeClient({ data: [{ id: A, original_filename: "a.jpg", bucket: "private" }], error: null }), A, null);
assert.equal(okWarn.ok, true);
assert.equal(okWarn.warning.token, A, "lookup succeeded with private media: warning + token");
// chunking: more ids than one chunk are looked up in several queries; an error in any later chunk still fails the whole check
const many = Array.from({ length: PRIVATE_MEDIA_LOOKUP_CHUNK + 1 }, (_, i) => ({ id: `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`, label: "block" }));
calls.length = 0;
await findPrivateMediaReferences(fakeClient({ data: [], error: null }), many);
assert.equal(calls.filter((c) => c[0] === "in").length, 2, "ids are chunked");
assert.ok(calls.filter((c) => c[0] === "in").every((c) => c[2].length <= PRIVATE_MEDIA_LOOKUP_CHUNK));
let n = 0;
const flaky = { from() { const q = { select() { return q; }, in() { return q; }, eq() { n += 1; return Promise.resolve(n === 1 ? { data: [], error: null } : { data: null, error: { message: "later chunk" } }); } }; return q; } };
console.error = () => {};
assert.equal(await findPrivateMediaReferences(flaky, many), null, "an error in a later chunk fails the check");
console.error = origError;
assert.ok(PRIVATE_MEDIA_CHECK_FAILED_MESSAGE.includes("nothing was saved or published"), "the failure message says nothing happened");

// ---- static wiring: the warning never blocks and runs before anything is written
const actions = readFileSync(new URL("../src/lib/admin/content-actions.ts", import.meta.url), "utf8").replace(/\r\n/g, "\n");
const save = actions.slice(actions.indexOf("export async function saveContentAction"), actions.indexOf("const TRANSITION_AUDIT"));
const warnAt = save.indexOf("needsPrivateMediaAcknowledgement(intent, currentStatus)");
assert.ok(warnAt > 0, "saveContentAction applies the D-19 check");
assert.ok(warnAt < save.indexOf('.from("content").update(record)') && warnAt < save.indexOf('.from("content")\n      .insert('), "the check runs before the content row is written");
assert.ok(/return \{ error: null, privateMediaWarning: check\.warning \}/.test(save), "an unacknowledged attempt returns a warning, not an error");
assert.ok(/if \(!check\.ok\) return \{ error: PRIVATE_MEDIA_CHECK_FAILED_MESSAGE \}/.test(save), "save: a failed lookup returns an error and writes nothing");
assert.ok(save.indexOf("!check.ok") < save.indexOf("isAcknowledged("), "save: the failure is handled before any acknowledgement is considered");
assert.ok(save.indexOf("mustStayPublishReady && !publicationId") < warnAt, "readiness errors still take precedence");
const status = actions.slice(actions.indexOf("export async function setContentStatusAction"), actions.indexOf("export async function deleteContentAction"));
assert.ok(/acknowledgedPrivateMediaToken\?: string/.test(status) && /status === "published" && before/.test(status), "the list/queue Publish shortcut is covered too");
assert.ok(status.indexOf("buildPrivateMediaWarning") < status.indexOf('.from("content").update(update)'), "the shortcut checks before it writes");
assert.ok(/coverError/.test(status) && status.indexOf("coverError") < status.indexOf("buildPrivateMediaWarning"), "the cover query error is no longer ignored");
assert.equal((status.match(/PRIVATE_MEDIA_CHECK_FAILED_MESSAGE/g) ?? []).length, 2, "shortcut: both a cover-lookup and a media-lookup failure return the error");
assert.ok(status.indexOf("!check.ok") < status.indexOf("isAcknowledged("), "shortcut: the failure is handled before any acknowledgement is considered");
for (const forbidden of ["blocked", "refuse"]) assert.ok(!/privateMediaWarning[^\n]*(blocked|refuse)/i.test(actions), `the warning must not block (${forbidden})`);
const form = readFileSync(new URL("../src/components/admin/ContentForm.tsx", import.meta.url), "utf8");
assert.ok(form.includes("state.privateMediaWarning") && form.includes('formData.set("acknowledge_private_media"'), "the editor shows the warning and resubmits with the acknowledgement");
assert.ok(/!state\.error && !state\.privateMediaWarning && submitted/.test(form), "a warning is not reported as a successful save");
const rows = readFileSync(new URL("../src/components/admin/ContentRowActions.tsx", import.meta.url), "utf8");
assert.ok(rows.includes("result?.privateMediaWarning") && rows.includes("privateWarning.warning.token"), "the row action shows the warning and resubmits with the acknowledgement");
console.log("private media warning tests passed");
