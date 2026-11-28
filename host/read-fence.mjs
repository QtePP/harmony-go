/**
 * Read fence for the model-facing file tools.
 *
 * dsh fences mutations only: `dsh-fs-sandbox` denies write/edit/remove under
 * `read-only` and outside the workspace root, but every mode permits reading
 * any path the process can open. The `read` / `read_image` tools therefore
 * reach `<filesDir>/dsh-home/.api-key`, `.git-token`, `.credentials.yaml`,
 * session logs, the ontology database and the cached utterances in
 * `local-gate-cache.json` — all of them live one directory above the
 * workspace the model is told to stay in.
 *
 * The fix is a deny list applied at the one helper every model-facing read
 * goes through (`resolveRegularReadTarget` in @deepseek-ai/dsh-tool-fs,
 * patched at payload-assembly time; see scripts/assemble-payload.mjs). The
 * policy lives here, as plain Node with no dsh imports, so it is unit-testable
 * off-device and reviewable in one screen.
 *
 * Roots come from two places, both absolute:
 *   - `DSH_READ_DENY`, a path-delimiter-separated list set by the ArkTS host
 *     (NodeHost.ets), so the phone's actual filesDir is the source of truth;
 *   - the `HOME` defaults below, which cover the same tree when that variable
 *     is missing (local runs, tests).
 *
 * Reads of the workspace, granted project directories and the payload docs
 * stay allowed: they are not under any deny root.
 */

import { isAbsolute, resolve, sep } from "node:path";

/** Paths under HOME that hold credentials, logs, cache or another app's data. */
const HOME_DENY_CHILDREN = [
  "dsh-home", // .api-key, .git-token, .credentials.yaml, sessions/, ontology/, *.log
  "patches", // user.patch.yml (capability toggles)
  "local-gate-cache.json", // up to 200 raw user utterances
  "shared", // images copied out of other apps' share grants
  "picked", // transcoded copies of the same images
  "node.log", // bridge log, includes the runtime's environment dump
  "bridge.log"
];

/** Siblings of filesDir that ship bundled material (rawfile/secrets.json). */
const HOME_DENY_SIBLINGS = [["..", "resources"]];

/**
 * Absolute deny roots for one device.
 *
 * @param {string} [home] - the app's files directory (defaults to HOME).
 * @param {string} [extra] - path-delimiter-separated extra roots.
 * @returns {string[]} absolute roots; descendants of a root are denied.
 */
export function readDenyRoots(home = process.env.HOME ?? "", extra = process.env.DSH_READ_DENY ?? "") {
	const roots = [];
	if (typeof home === "string" && home.length > 0) {
		for (const child of HOME_DENY_CHILDREN) roots.push(resolve(home, child));
		for (const parts of HOME_DENY_SIBLINGS) roots.push(resolve(home, ...parts));
	}
	if (typeof extra === "string" && extra.length > 0) {
		for (const one of extra.split(process.platform === "win32" ? ";" : ":")) {
			const trimmed = one.trim();
			if (trimmed.length > 0) roots.push(resolve(trimmed));
		}
	}
	return roots;
}

/**
 * Whether an absolute path is inside (or equal to) one of the deny roots.
 *
 * @param {string} absolutePath - path to judge.
 * @param {string[]} roots - deny roots, already absolute.
 * @returns {boolean} true when the read must be refused.
 */
export function isReadDenied(absolutePath, roots) {
	if (typeof absolutePath !== "string" || absolutePath.length === 0) return false;
	const target = resolve(absolutePath);
	for (const root of roots) {
		if (target === root) return true;
		const prefix = root.endsWith(sep) ? root : root + sep;
		if (target.startsWith(prefix)) return true;
	}
	return false;
}

/**
 * Refuse a model-facing read that targets a deny root.
 *
 * The thrown error carries the same `FS_SANDBOX_DENIED` code the mutation
 * fence uses, so the model sees a policy denial (and the escalation hint)
 * rather than a mysterious missing file.
 *
 * @param {string} targetKey - the canonical absolute path the provider resolved.
 * @param {string} [displayPath] - the path as the model spelled it, for the message.
 * @param {string[]} [roots] - deny roots; defaults to the device policy.
 * @returns {void}
 * @throws {Error} when the target is denied.
 */
export function assertReadAllowed(targetKey, displayPath, roots = readDenyRoots()) {
	const shown = typeof displayPath === "string" && displayPath.length > 0 ? displayPath : targetKey;
	const candidates = [targetKey];
	if (typeof displayPath === "string" && isAbsolute(displayPath)) candidates.push(displayPath);
	for (const candidate of candidates) {
		if (!isReadDenied(candidate, roots)) continue;
		const error = new Error(
			`cannot read "${shown}": this path is outside the area the model may read (app credentials, logs, sessions and other apps' shared data are fenced)`
		);
		error.code = "FS_SANDBOX_DENIED";
		throw error;
	}
}
