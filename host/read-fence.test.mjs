/**
 * Unit tests for the model-facing read fence.
 *
 * The module has no dsh imports on purpose, so this suite runs anywhere:
 *   node --test host/read-fence.test.mjs
 *
 * It is also copied into the payload root and can be run there:
 *   node --test read-fence.test.mjs
 */

import assert from "node:assert/strict";
import { test } from "node:test";
import { resolve } from "node:path";

import { assertReadAllowed, isReadDenied, readDenyRoots } from "./read-fence.mjs";

const HOME = "/data/storage/el2/base/haps/entry/files";

test("deny roots cover credentials, sessions, cache and bundled resources", () => {
	const roots = readDenyRoots(HOME, "");
	assert.ok(roots.includes(resolve(HOME, "dsh-home")));
	assert.ok(roots.includes(resolve(HOME, "patches")));
	assert.ok(roots.includes(resolve(HOME, "local-gate-cache.json")));
	assert.ok(roots.includes(resolve(HOME, "shared")));
	assert.ok(roots.includes(resolve(HOME, "..", "resources")));
});

test("the api key, git token and credentials store are denied", () => {
	const roots = readDenyRoots(HOME, "");
	for (const file of [".api-key", ".git-token", ".credentials.yaml", "sessions/s1/session.v4.jsonl.zstd", "ontology/ontology.db", "bridge.log"]) {
		assert.equal(isReadDenied(resolve(HOME, "dsh-home", file), roots), true, file);
	}
});

test("bundled and local secrets outside dsh-home are denied", () => {
	const roots = readDenyRoots(HOME, "");
	assert.equal(isReadDenied(resolve(HOME, "local-gate-cache.json"), roots), true);
	assert.equal(isReadDenied(resolve(HOME, "..", "resources", "rawfile", "secrets.json"), roots), true);
	assert.equal(isReadDenied(resolve(HOME, "node.log"), roots), true);
});

test("the workspace, project workspaces and payload docs stay readable", () => {
	const roots = readDenyRoots(HOME, "");
	for (const file of [
		resolve(HOME, "workspace/notes.md"),
		resolve(HOME, "workspaces/project-1/report.md"),
		resolve(HOME, "payload/docs/ARCHITECTURE.md"),
		resolve(HOME, "payload/bootstrap.cjs")
	]) {
		assert.equal(isReadDenied(file, roots), false, file);
	}
});

test("a granted directory outside the app sandbox is readable", () => {
	const roots = readDenyRoots(HOME, "");
	assert.equal(isReadDenied("/storage/Users/currentUser/Documents/plan.md", roots), false);
});

test("prefix matching is component-wise, not string-wise", () => {
	const roots = readDenyRoots(HOME, "");
	assert.equal(isReadDenied(resolve(HOME, "dsh-home-evil/x"), roots), false);
	assert.equal(isReadDenied(resolve(HOME, "dsh-home/../workspace/a.md"), roots), false);
});

test("assertReadAllowed refuses a secret and names the spelled path", () => {
	assert.throws(
		() => assertReadAllowed(resolve(HOME, "dsh-home/.api-key"), "~/dsh-home/.api-key", readDenyRoots(HOME, "")),
		(error) => error.code === "FS_SANDBOX_DENIED" && error.message.includes("~/dsh-home/.api-key")
	);
});

test("assertReadAllowed permits a workspace file", () => {
	assert.doesNotThrow(() => assertReadAllowed(resolve(HOME, "workspace/a.md"), "a.md", readDenyRoots(HOME, "")));
});

test("DSH_READ_DENY adds absolute roots", () => {
	const roots = readDenyRoots(HOME, "/tmp/secret-dir:/opt/other");
	assert.equal(isReadDenied("/tmp/secret-dir/key", roots), true);
	assert.equal(isReadDenied("/opt/other", roots), true);
	assert.equal(isReadDenied("/tmp/secret-dir-evil/key", roots), false);
});
