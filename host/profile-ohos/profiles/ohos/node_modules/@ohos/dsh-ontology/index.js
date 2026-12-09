/**
 * @ohos/dsh-ontology — the user's durable, queryable self, on the device.
 *
 * The shell already had `user_profile`: a marked block inside AGENTS.md that
 * every session loads. It works for a dozen sentences, but it cannot answer
 * "who is my mother", cannot keep "I used to run, now I don't" from turning
 * into two contradictory facts, and cannot be audited or exported without
 * parsing prose. This plugin is the structured successor:
 *
 *   <DSH_HOME>/ontology/ontology.db      SQLite: entities + facts + history
 *   <DSH_HOME>/ontology/snapshot.json    what the app panel reads
 *   <DSH_HOME>/ontology/summary.md       human-readable export
 *   <DSH_HOME>/ontology/commands/*.json  one file per panel action (delete)
 *
 * Model surface:
 *   - `ontology` tool: remember / correct / forget / search / list / export.
 *   - pinned facts (identity, language, allergies, diet, communication style)
 *     are NOT injected; only a predicate index is given at session start, and values are pulled by `search`
 *     (2026-12-04: 陈景翀的「不提前注入 / 命中才注入 / 可信叶剪枝」).
 *     through `agent/pre-step`; everything else is fetched on demand.
 *
 * Storage stays local, but facts injected into a prompt are sent to the model
 * provider like any other message — the docs are explicit about that.
 */
import { createUserMessage } from "@deepseek-ai/dsh-llm";
import { defineTool } from "@deepseek-ai/dsh-tools";
import {
	appendFileSync,
	chmodSync,
	existsSync,
	mkdirSync,
	readFileSync,
	readdirSync,
	renameSync,
	statSync,
	unlinkSync,
	watch,
	writeFileSync,
} from "node:fs";
import { createHash, randomUUID } from "node:crypto";
import { homedir } from "node:os";
import { basename, dirname, isAbsolute, join, resolve } from "node:path";
import { describeCatalog, describePredicates, predicateCatalog, predicateList, suggestPredicate } from "./lib/vocab.js";
import { operatorView, operatorViewJson } from "./lib/view.js";
import { surfaceFromView } from "./lib/surface.js";
import { buildSnapshot, renderMarkdown, renderPinned, renderTurtle } from "./lib/render.js";
// 2026-12-04 11:4x：命中台账 + 置信度递增（陈景翀的「决策树 DFS + 惰性注入 + 可信叶子」）
import { buildOntologyIndex, readHits, recordHits, trustOf, trustMarker } from "./lib/hits.js";
import { runMetric } from "./lib/metrics.js";
import { extractCandidates } from "./lib/auto-capture.js";
import { coerceObservationValue, hourBucket, normalizeObservation, rejectionOf, shouldRecord } from "./lib/observe.js";
import { recordViaObserver, sampleDeviceState, sampleState, sampleScene } from "./lib/sampler.js";
import { readTailText, sceneBacklog } from "./lib/scene-backfill.js";
import { mapLegacyFact, parseLegacyFacts, stripLegacyBlock } from "./lib/legacy-profile.js";
import { lineOf, recordOf, removedPinned } from "./lib/injection.js";

const name = "ontology";
const inject = ["tools", "agents"];
const TAG = "[ontology]";
const COMMAND_RE = /^fact_[0-9a-f]{8,32}$/;

/** @type {any} */
let store = null;
/** @type {any} */
let storeApi = null;
/** @type {Promise<any> | null} */
let ready = null;
/** @type {string | null} */
let initError = null;
/** @type {string} */
let dataDir = "";
/** @type {string} */
let commandDir = "";
/** @type {string} */
let dbPath = "";
/** @type {{at: string, ok: boolean, message: string} | null} */
let lastCommand = null;
/** @type {import('node:fs').FSWatcher | null} */
let watcher = null;
/** @type {NodeJS.Timeout | null} */
let timer = null;
/** @type {WeakMap<object, {version: number, signature: string, hadPinned: boolean}>} */
const injected = new WeakMap();
/** Latest real user text per agent; auto-capture runs at turn close, not per step. */
const latestUserText = new WeakMap();

/** @returns {string} harness home. */
function harnessHome() {
	const configured = process.env.DSH_HOME;
	if (typeof configured === "string" && configured.length > 0) return configured;
	return join(homedir(), "dsh-home");
}

/**
 * The default project workspace. `DSH_HOME` is `<filesDir>/dsh-home`, so its
 * parent is the app files root; `HOME` is set to that root by NodeHost and is
 * preferred when the real workspace exists.
 * @returns {string} absolute workspace path.
 */
function workspaceRoot() {
	const home = process.env.HOME;
	if (typeof home === "string" && home.length > 0) {
		const candidate = join(home, "workspace");
		if (existsSync(candidate)) return candidate;
	}
	return join(dirname(harnessHome()), "workspace");
}

/** @param {string} target - path. @param {string} body - UTF-8 text. */
function writeAtomic(target, body) {
	const staging = `${target}.${randomUUID()}.tmp`;
	writeFileSync(staging, body, { encoding: "utf8", mode: 0o600 });
	try {
		chmodSync(staging, 0o600);
	} catch {
		/* the device may ignore mode bits on some mounts; the sandbox still applies */
	}
	renameSync(staging, target);
	try {
		chmodSync(target, 0o600);
	} catch {
		/* see above */
	}
}

/** Kept small: the chip only needs the latest few injections. */
const INJECTION_MAX_BYTES = 256 * 1024;

/** Auto-capture is deterministic and local; `DSH_ONTOLOGY_AUTOCAPTURE=0` opts out. */
const AUTO_CAPTURE_OFF = process.env.DSH_ONTOLOGY_AUTOCAPTURE === "0";

/**
 * Extract text blocks from one user message.
 * @param {any} message - UserMessage-like object.
 * @returns {string} concatenated text.
 */
function messageText(message) {
	const blocks = Array.isArray(message?.content) ? message.content : [];
	return blocks
		.filter((block) => block?.type === "text" && typeof block.text === "string")
		.map((block) => block.text)
		.join("\n")
		.trim();
}

/**
 * Append one injection record for the app.
 *
 * ACP does not surface the durable user message this plugin prepends, so the
 * phone would otherwise have no way to say "本轮带入 N 条记忆". Synchronous on
 * purpose: the record must be on disk before the assistant message lands, and
 * one short line is cheaper than a race.
 */
function logInjection(sessionId, turn, step, facts, removed) {
	if (typeof sessionId !== "string" || sessionId.length === 0) return;
	try {
		const record = recordOf({ sessionId, turn, step, facts, removed });
		if (record === null) return;
		const file = join(dataDir, "injections.jsonl");
		appendFileSync(file, lineOf(record), { encoding: "utf8", mode: 0o600 });
		try {
			chmodSync(file, 0o600);
		} catch {
			/* the sandbox still applies */
		}
		if (statSync(file).size > INJECTION_MAX_BYTES) {
			renameSync(file, `${file}.1`);
		}
	} catch (error) {
		// A chip is an explanation, not a turn requirement; never fail a step.
		console.warn(`${TAG} injection log failed: ${error instanceof Error ? error.message : String(error)}`);
	}
}

/** Write the panel snapshot and the human-readable summary. */
function writeSnapshot() {
	if (store === null || storeApi === null) return;
	try {
		const overview = storeApi.overview(store);
		const facts = storeApi.liveFacts(store, 400);
		const deleted = storeApi.deletedFacts(store, 10);
		const pending = storeApi.pendingFacts(store, 50);
		const snapshot = buildSnapshot(facts, overview, lastCommand, undefined, deleted, pending);
		writeAtomic(join(dataDir, "snapshot.json"), JSON.stringify(snapshot, null, 2));
		// 2026-12-01（受限视图 v0 接线 · 写入端）：运营位只读这一份投影，不读全量 snapshot.json。
		// 白名单在 lib/view.js（代码，不可配置）；形状是扁平的
		// { memoryCount, name?, language?, communicationStyle? }——不是带 counts/facts 的快照结构。
		const cardView = operatorView("formkit.card", { facts, counts: overview.counts });
		writeAtomic(join(dataDir, "operator-view.json"), operatorViewJson("formkit.card", { facts, counts: overview.counts }));
		// 2026-12-05 23:0x（A2UI 下发 · 底座侧闭环）：把同一份投影再包成 A2UI v1.0 `createSurface` 落 `surface.json`。
		// 为什么落盘而不是只在内存：渲染器/A2UI 消费方还不存在，先让「可直接渲染的结构化响应」有个**可验收的产物**——
		// `hong-view-check` 会连它一起验（version/createSurface/dataModel 白名单）；卡面仍走 ArkTS，不受影响。
		writeAtomic(join(dataDir, "surface.json"), JSON.stringify(surfaceFromView("formkit.card", cardView), null, 2));
		const all = storeApi.liveFacts(store, 2000);
		writeAtomic(join(dataDir, "summary.md"), renderMarkdown(all, overview));
	} catch (error) {
		console.log(`${TAG} snapshot failed: ${error?.message ?? error}`);
	}
}

/** How many recent behaviour events to scan for the one-per-hour rule. */
const BEHAVIOR_SCAN_LINES = 200;
/**
 * 留迟补洞的回看窗口与单次上限（2026-12-09）。
 *
 * 24 小时：够覆盖一次「App 在后台一夜」；再长就超出 `readTailText` 的 256 KB 尾部预算
 * （前台最密 12 条/小时 ≈ 6 KB/小时 → 24 小时 ≈ 144 KB）。
 * 48 条：24 小时 × 两种 kind 的余量；到上限说明窗口本身有问题，宁可少补也不一次刷爆事件流。
 */
const BACKFILL_HOURS = 24;
const BACKFILL_MAX = 48;

/**
 * The end-side behaviour event stream (`docs/BASE-SIGNALS.md` §3, data model B).
 *
 * One JSON line per observation; the file is an append-only time series, NOT
 * the fact graph — behaviour is high-frequency and noisy, so it stays out of
 * `ontology.db` until a pattern is stable enough to become a predicate.
 *
 * @returns {string} absolute path of `behavior/events.jsonl` under dsh-home.
 */
function behaviorPath() {
	return join(dataDir, "behavior", "events.jsonl");
}

/** The last sampling decision, so "no events yet" can be told from "sampling failing". */
function sampleStatePath() {
	return join(dataDir, "behavior", "last-sample.json");
}

/**
 * Persist one sampling decision (best-effort; a diagnostic must never break a turn).
 *
 * @param {{lastBucket: string, recorded: boolean, reason: string}} result - sampler result.
 * @returns {void}
 */
function recordSampleState(result) {
	try {
		mkdirSync(dirname(sampleStatePath()), { recursive: true, mode: 0o700 });
		writeAtomic(sampleStatePath(), JSON.stringify(sampleState(result, Date.now())));
	} catch {
		/* diagnostics are best-effort */
	}
}

/** The last late-ingest decision, so "no gap" can be told from "backfill broken" (`scene-backfill.js`). */
function backfillStatePath() {
	return join(dataDir, "behavior", "last-backlog.json");
}

/**
 * Persist one late-ingest decision (best-effort; a diagnostic must never break a turn).
 *
 * Why a file: without it, "the last 24 hours had no gap" and "backfill never ran /
 * threw" look identical — the exact silence trap `last-sample*.json` was added for.
 *
 * @param {{nowMs: number, hours: number, max: number, reason: string|null, lines: number, malformed: number,
 *   unusable: number, future: number, outsideWindow: number, currentHour: number, buckets: number,
 *   candidates: number, beyondCap: number, recorded: number, skipped: number, failed: number}} outcome
 * @returns {void}
 */
function recordBackfillState(outcome) {
	try {
		mkdirSync(dirname(backfillStatePath()), { recursive: true, mode: 0o700 });
		writeAtomic(backfillStatePath(), JSON.stringify({
			v: 1,
			ts: new Date(outcome.nowMs).toISOString(),
			windowHours: outcome.hours,
			max: outcome.max,
			reason: outcome.reason,
			lines: outcome.lines,
			malformed: outcome.malformed,
			unusable: outcome.unusable,
			future: outcome.future,
			outsideWindow: outcome.outsideWindow,
			currentHour: outcome.currentHour,
			buckets: outcome.buckets,
			candidates: outcome.candidates,
			beyondCap: outcome.beyondCap,
			recorded: outcome.recorded,
			skipped: outcome.skipped,
			failed: outcome.failed,
		}));
	} catch {
		/* diagnostics are best-effort */
	}
}

/**
 * Read the most recent stored observations (bad lines are ignored, not fatal).
 *
 * @param {number} [limit] - max lines from the tail.
 * @returns {object[]} parsed observations, oldest first.
 */
function recentObservations(limit = BEHAVIOR_SCAN_LINES) {
	try {
		const file = behaviorPath();
		if (!existsSync(file)) return [];
		const lines = readFileSync(file, "utf8").split("\n").filter((line) => line.trim().length > 0);
		const out = [];
		for (const line of lines.slice(-limit)) {
			try {
				const parsed = JSON.parse(line);
				if (parsed !== null && typeof parsed === "object") out.push(parsed);
			} catch {
				/* one bad line must not hide the rest */
			}
		}
		return out;
	} catch {
		return [];
	}
}

/**
 * Record one sanitised observation, honouring the one-per-kind-per-hour rule.
 *
 * @param {object} args - tool arguments: kind / value / ref / ts.
 * @returns {{ok: boolean, recorded?: boolean, summary: string, event?: object}} tool result.
 */
function observeEvent(args) {
	const raw = { kind: args.kind, value: coerceObservationValue(args.kind, args.value), ref: args.ref ?? args.evidence, ts: args.ts };
	const rejected = rejectionOf(raw);
	if (rejected !== null) return { ok: false, summary: `observation rejected: ${rejected}` };
	const normalized = normalizeObservation(raw);
	if (normalized === null) return { ok: false, summary: "observation rejected: invalid" };
	const observation = { ...normalized, ts: normalized.ts ?? new Date().toISOString() };
	const decision = shouldRecord(recentObservations(), observation);
	if (!decision.record) {
		return { ok: true, recorded: false, summary: `skipped: ${observation.kind} already recorded this hour` };
	}
	mkdirSync(dirname(behaviorPath()), { recursive: true, mode: 0o700 });
	appendFileSync(behaviorPath(), `${JSON.stringify(observation)}\n`, { encoding: "utf8", mode: 0o600 });
	return {
		ok: true,
		recorded: true,
		summary: `recorded ${observation.kind}=${String(observation.value)}`,
		event: observation,
	};
}

/** Local-hour key of the last behaviour sample; "" = never sampled this process. */
let lastSampledHour = "";
let lastSceneHour = "";

/**
 * Sample the App's own startup snapshot into the behaviour stream, at most once
 * per local hour.
 *
 * Why here: the App already writes `DEVICE-STATE.md` (calendar count / clipboard
 * presence) so the Node side needs no bridge for this signal, and per-hour
 * sampling is the self-decided trigger (event-driven + sample, no always-on
 * listener — `docs/OS-INTEGRATION.md:112`). A failed sample must never break a
 * turn, so everything is swallowed.
 *
 * @returns {void}
 */
function runSampling() {
	try {
		const result = sampleDeviceState({
			now: Date.now(),
			lastBucket: lastSampledHour,
			readDeviceState: () => {
				const file = join(workspaceRoot(), "DEVICE-STATE.md");
				return existsSync(file) ? readFileSync(file, "utf8") : null;
			},
			// 2026-12-03 真机发现：observeEvent 自己还有一层「同 kind 同小时」去重；它跳过时返回
			// `{ok:true, recorded:false}`（把「跳过」当正常返回）。只判 ok 会漏 → last-sample 谎报 recorded。
			// 2026-12-04 真机又见到一次（events 06:28、last-sample 06:34 recorded:true），
			// 所以判据收进 `recordViaObserver`（ok===true 且 recorded===true 才算写成功），可单测。
			record: (observation) => recordViaObserver(
				{ kind: observation.kind, value: String(observation.value), ref: observation.ref, ts: observation.ts },
				observeEvent,
			),
		});
		lastSampledHour = result.lastBucket;
		if (result.reason !== "same_hour") recordSampleState(result);

		// 场景快照 → scene_state 观测（2026-12-04 22:0x）：读 behavior/events.jsonl 最后一行，
		// 每小时最多一条；last-sample-scene.json 同 last-sample.json，用来区分「没跑」与「跑了没数据」。
		// 2026-12-09：改读**文件尾部**而不是整份（原始流无上界；256 KB 覆盖 24 小时的前台节奏），
		// 同一份文本再交给下面的留迟补洞。
		// 2026-12-04 22:04 真机首跑抓到：场景历史在 <dsh-home>/behavior/events.jsonl，
		// 不是 <workspace>/behavior/——用 workspaceRoot() 会读不到（last-sample-scene 记 no_file）。
		const sceneText = readTailText(join(harnessHome(), "behavior", "events.jsonl"));
		const sceneNow = Date.now();
		const sceneResult = sampleScene({
			now: sceneNow,
			lastBucket: lastSceneHour,
			readScene: () => sceneText,
			record: (observation) => recordViaObserver(observation, observeEvent),
		});
		lastSceneHour = sceneResult.lastBucket;
		if (sceneResult.reason !== "same_hour") {
			try {
				mkdirSync(dirname(sampleStatePath()), { recursive: true, mode: 0o700 });
				writeAtomic(join(dirname(sampleStatePath()), "last-sample-scene.json"), JSON.stringify(sampleState(sceneResult, sceneNow)));
			} catch {
				/* 诊断 best-effort */
			}
		}

		// 留迟补洞（2026-12-09）：turn 断了的那几个小时，ArkTS 在后台仍写了原始快照，
		// 但 sampleScene 只取最后一行 → 那几个小时的桶永久缺失。这里按窗口回填：
		// 每个缺失小时一条、ts/ref 取原始快照本身、同 kind 同小时去重仍交给 observeEvent。
		// 当前小时不补（sampleScene 是它的单写者）；一次最多 48 条；失败只记诊断，不影响 turn。
		try {
			const currentBucket = hourBucket(new Date(sceneNow).toISOString()) ?? "";
			const backlog = sceneBacklog({ text: sceneText, now: sceneNow, hours: BACKFILL_HOURS, max: BACKFILL_MAX, excludeBucket: currentBucket });
			let recorded = 0;
			let skipped = 0;
			let failed = 0;
			for (const observation of backlog.observations) {
				try {
					recordViaObserver(observation, observeEvent);
					recorded += 1;
				} catch (error) {
					if (error?.recordSkipped === true) skipped += 1;
					else failed += 1;
				}
			}
			recordBackfillState({ ...backlog.stats, reason: backlog.reason, hours: BACKFILL_HOURS, max: BACKFILL_MAX, recorded, skipped, failed, nowMs: sceneNow });
		} catch {
			/* backfill is best-effort; a turn must never fail because of it */
		}
	} catch {
		/* sampling is best-effort; a turn must never fail because of it */
	}
}

/**
 * One-time import of the legacy user_profile managed block from AGENTS.md.
 * Dry-run by default: `apply: false` only previews the mapping.
 * @param {boolean} apply - write facts, back up the file, clear the block.
 * @returns {{ok: boolean, count: number, imported: number, duplicates: number, failed: number, backup: string | null, preview: string[], message: string}} outcome.
 */
function migrateLegacyProfile(apply) {
	const file = join(harnessHome(), "AGENTS.md");
	let body = "";
	try {
		body = readFileSync(file, "utf8");
	} catch {
		return {
			ok: true,
			count: 0,
			imported: 0,
			duplicates: 0,
			skipped: 0,
			failed: 0,
			backup: null,
			preview: [],
			message: "no AGENTS.md; nothing to migrate",
		};
	}
	const facts = parseLegacyFacts(body);
	if (facts.length === 0) {
		return {
			ok: true,
			count: 0,
			imported: 0,
			duplicates: 0,
			skipped: 0,
			failed: 0,
			backup: null,
			preview: [],
			message: "no legacy user_profile block; nothing to migrate",
		};
	}
	const mapped = facts.map((fact) => ({ fact, ...mapLegacyFact(fact.text) }));
	const preview = mapped.map(({ fact, predicate, object, qualifier }) =>
		`${fact.date.length > 0 ? fact.date : "(no date)"} · ${predicate} = ${object}${qualifier ? ` (${qualifier})` : ""}`,
	);
	if (!apply) {
		return {
			ok: true,
			count: facts.length,
			imported: 0,
			duplicates: 0,
			skipped: 0,
			failed: 0,
			backup: null,
			preview,
			message: `dry-run: ${facts.length} legacy fact${facts.length === 1 ? "" : "s"} would be imported`,
		};
	}
	const backup = join(harnessHome(), `AGENTS.md.bak-${new Date().toISOString().replaceAll(":", "-").replaceAll(".", "-")}`);
	writeAtomic(backup, body);
	let imported = 0;
	let duplicates = 0;
	let skipped = 0;
	const failed = [];
	for (const { fact, predicate, object, qualifier } of mapped) {
		try {
			const outcome = storeApi.remember(store, {
				subject: "self",
				predicate,
				object,
				qualifier,
				source: "migrated",
				sourceKind: "migration",
				sourceRef: "AGENTS.md#user-profile",
				observedAt: fact.date.length > 0 ? `${fact.date}T00:00:00.000Z` : undefined,
				preserveNewer: true,
			});
			if (outcome.skipped) skipped++;
			else if (outcome.duplicate) duplicates++;
			else imported++;
		} catch (error) {
			failed.push(`${fact.text}: ${error?.message ?? error}`);
		}
	}
	if (failed.length > 0) {
		return {
			ok: false,
			count: facts.length,
			imported,
			duplicates,
			skipped,
			failed: failed.length,
			backup,
			preview: [...preview, ...failed],
			message: `imported ${imported}, duplicates ${duplicates}, skipped older ${skipped}, failed ${failed.length}; AGENTS.md left unchanged`,
		};
	}
	writeAtomic(file, stripLegacyBlock(body));
	writeSnapshot();
	return {
		ok: true,
		count: facts.length,
		imported,
		duplicates,
		skipped,
		failed: 0,
		backup,
		preview,
		message: `imported ${imported}, duplicates ${duplicates}, skipped older ${skipped}; legacy block cleared (backup: ${backup})`,
	};
}

/** Apply one UI command file; returns true when the store changed. */
function applyCommand(fileName) {
	const path = join(commandDir, fileName);
	let command;
	try {
		command = JSON.parse(readFileSync(path, "utf8"));
	} catch (error) {
		lastCommand = { at: new Date().toISOString(), ok: false, message: `bad command file: ${error?.message ?? error}` };
		try {
			unlinkSync(path);
		} catch {
			/* retried on the next tick */
		}
		return true;
	}
	try {
		const op = String(command.op ?? "");
		if (op === "export-bundle") {
			const written = exportOntology("bundle", true);
			lastCommand = {
				at: new Date().toISOString(),
				ok: true,
				message: `bundle: ${written.workspacePath ?? written.path}`,
			};
		} else if (op === "import-latest") {
			const outcome = importLatestBundle();
			lastCommand = {
				at: new Date().toISOString(),
				ok: outcome !== null,
				message: outcome === null
					? "no ontology bundle found under workspace/ontology"
					: `imported ${outcome.imported}, skipped ${outcome.skipped}, superseded ${outcome.superseded}, conflicts ${Array.isArray(outcome.conflicts) ? outcome.conflicts.length : 0}`,
			};
		} else {
			const factId = String(command.factId ?? "");
			if (!COMMAND_RE.test(factId)) throw new Error("invalid fact id");
			if (op === "confirm") {
				const outcome = storeApi.confirmProposed(store, factId);
				lastCommand = {
					at: new Date().toISOString(),
					ok: true,
					message: outcome.duplicate
						? "already live; candidate dropped"
						: `confirmed ${outcome.fact.predicate} = ${outcome.fact.object}${outcome.historical ? " (older, kept as history)" : ""}`,
				};
			} else if (op === "reject") {
				storeApi.rejectProposed(store, factId);
				lastCommand = { at: new Date().toISOString(), ok: true, message: "candidate ignored" };
			} else {
				if (op !== "forget" && op !== "purge") throw new Error(`unsupported op ${JSON.stringify(op)}`);
				const outcome = storeApi.forget(store, { factId, hard: op === "purge" });
				lastCommand = {
					at: new Date().toISOString(),
					ok: true,
					message: `${op}: ${outcome.count} fact${outcome.count === 1 ? "" : "s"}`,
				};
			}
		}
	} catch (error) {
		lastCommand = { at: new Date().toISOString(), ok: false, message: String(error?.message ?? error) };
	}
	try {
		unlinkSync(path);
	} catch {
		/* the next tick retries the unlink, not the operation */
	}
	return true;
}

/** Drain up to 20 queued panel commands. */
function drainCommands() {
	if (store === null) return;
	let names;
	try {
		names = readdirSync(commandDir).filter((entry) => entry.endsWith(".json")).slice(0, 20);
	} catch {
		return;
	}
	if (names.length === 0) return;
	let changed = false;
	for (const fileName of names) changed = applyCommand(fileName) || changed;
	if (changed) writeSnapshot();
}

/** Watch the command directory and poll as a fallback (fs.watch is advisory). */
function startCommands() {
	if (watcher !== null) return;
	try {
		watcher = watch(commandDir, { persistent: false }, () => drainCommands());
	} catch (error) {
		console.log(`${TAG} command watch unavailable: ${error?.message ?? error}`);
	}
	timer = setInterval(drainCommands, 1500);
	timer.unref?.();
}

/** Stop watcher and timer. */
function stopCommands() {
	if (watcher !== null) {
		try {
			watcher.close();
		} catch {
			/* already closed */
		}
		watcher = null;
	}
	if (timer !== null) {
		clearInterval(timer);
		timer = null;
	}
}

/**
 * Open the store, write the first snapshot, and start the command watcher.
 * Never throws: a failed store leaves the tool registered with an error text.
 * @returns {Promise<any | null>} the store API module, or null.
 */
async function init() {
	try {
		dataDir = join(harnessHome(), "ontology");
		commandDir = join(dataDir, "commands");
		dbPath = join(dataDir, "ontology.db");
		mkdirSync(dataDir, { recursive: true, mode: 0o700 });
		mkdirSync(commandDir, { recursive: true, mode: 0o700 });
		storeApi = await import("./lib/store.js");
		store = storeApi.openStore(dbPath);
		try {
			chmodSync(dbPath, 0o600);
		} catch {
			/* mode bits are advisory on this platform */
		}
		writeSnapshot();
		startCommands();
		const overview = storeApi.overview(store);
		console.log(
			`${TAG} ready version=${overview.version} facts=${overview.counts.facts} entities=${overview.counts.entities} pinned=${overview.counts.pinned} db=${dbPath}`,
		);
		return storeApi;
	} catch (error) {
		initError = String(error?.stack ?? error);
		store = null;
		console.log(`${TAG} unavailable: ${initError}`);
		return null;
	}
}

/**
 * Export the live ontology.
 * @param {string} format - `markdown` | `json` | `turtle` | `bundle`.
 * @param {boolean} [toWorkspace] - also copy the bundle into the default workspace for sync.
 * @returns {{path: string, workspacePath: string | null, bytes: number, format: string}} written file.
 */
function exportOntology(format, toWorkspace = false) {
	const facts = storeApi.liveFacts(store, 2000);
	const overview = storeApi.overview(store);
	const stamp = new Date().toISOString();
	let fileName;
	let body;
	if (format === "bundle") {
		// Timestamped on purpose: project sync refuses to overwrite an existing
		// path, so a fixed name would be skipped on the second sync.
		fileName = `ontology-bundle-${stamp.replaceAll(":", "-").replaceAll(".", "-")}.json`;
		body = JSON.stringify(storeApi.exportBundle(store), null, 2);
	} else if (format === "turtle") {
		fileName = "export.ttl";
		body = renderTurtle(facts, storeApi.listEntities(store), stamp);
	} else if (format === "json") {
		fileName = "export.json";
		body = JSON.stringify(buildSnapshot(facts, overview, lastCommand, stamp), null, 2);
	} else {
		fileName = "export.md";
		body = renderMarkdown(facts, overview, stamp);
	}
	const target = join(dataDir, fileName);
	writeAtomic(target, body);
	let workspacePath = null;
	if (toWorkspace) {
		const dir = join(workspaceRoot(), "ontology");
		mkdirSync(dir, { recursive: true, mode: 0o700 });
		workspacePath = join(dir, fileName);
		writeAtomic(workspacePath, body);
	}
	return { path: target, workspacePath, bytes: Buffer.byteLength(body, "utf8"), format };
}

/**
 * Import one bundle file. The path must stay inside the harness home so a
 * model-supplied path cannot read arbitrary device files.
 * @param {string} pathInput - absolute path or path relative to the harness home.
 * @returns {{entitiesCreated: number, imported: number, skipped: number, superseded: number, path: string}} outcome.
 */
function importOntologyFile(pathInput) {
	const raw = String(pathInput ?? "").trim();
	if (raw.length === 0) throw new Error("path is required");
	const home = harnessHome();
	const target = resolve(isAbsolute(raw) ? raw : join(home, raw));
	const homeRoot = resolve(home);
	// The workspace is a sibling of dsh-home, not inside it. Both live under
	// the app files root, which is the trust boundary for a model-supplied path.
	const filesRoot = resolve(process.env.HOME && process.env.HOME.length > 0 ? process.env.HOME : dirname(homeRoot));
	const inside = (root) => target === root || target.startsWith(`${root}/`);
	if (!inside(homeRoot) && !inside(filesRoot)) {
		throw new Error("path must stay inside the app files directory");
	}
	const bundle = JSON.parse(readFileSync(target, "utf8"));
	const outcome = storeApi.importBundle(store, bundle, { sourceRef: `bundle:${basename(target)}` });
	writeSnapshot();
	return { ...outcome, path: target };
}

/**
 * Import the newest bundle a project sync dropped into the default workspace.
 * @returns {object | null} outcome, or null when there is no bundle.
 */
function importLatestBundle() {
	const dir = join(workspaceRoot(), "ontology");
	let names = [];
	try {
		names = readdirSync(dir).filter((entry) => /^ontology-bundle-.*\.json$/.test(entry)).sort();
	} catch {
		return null;
	}
	if (names.length === 0) return null;
	const target = join(dir, names[names.length - 1]);
	const outcome = importOntologyFile(target);
	// Keep the imported bundle for audit but take it out of the "latest" slot:
	// otherwise a second tap would resurrect facts the user deleted after import.
	try {
		renameSync(target, `${target}.imported`);
	} catch {
		/* the import already succeeded; a failed rename only affects retry hygiene */
	}
	return outcome;
}

/** Build the one-line summary of a per-fact action. */
function factLine(api, fact) {
	return api.factLine(fact);
}

/**
 * Mount the tool, the pre-step injection, and the lifecycle cleanup.
 * @param {import('@deepseek-ai/cordis').Context} ctx - plugin context.
 */
function apply(ctx) {
	ready = init();

	ctx.effect(() => () => {
		stopCommands();
		try {
			storeApi?.closeStore(store);
		} catch {
			/* disposal must not throw */
		}
		store = null;
	}, "ontology.store");

	// A tool description says what it CAN do; a system section says when to do
	// it. Without this the model tends to wait for an explicit "remember".
	ctx.inject(["systemPrompt"], (systemCtx) => {
		systemCtx.systemPrompt.section({
			name: "ontology",
			order: 60,
			text:
				"You have a durable on-device ontology about this user. When the user states a stable fact about themselves " +
				"— name, language, timezone, allergy, diet, relationship, project, goal, or a promise — call `ontology` with " +
				"action 'remember' (or 'correct' if it replaces an earlier value). Set `source_kind: 'user'` when the user said " +
				"it explicitly; the default is 'model' for something you inferred. Do not ask permission for ordinary facts, " +
				"and do not store one-off conversation details, credentials, or identity numbers. **Pinned facts are NOT " +
				"auto-injected** — the conversation starts with only a predicate index. When you need a value, call `search` " +
				"first; a hit comes back marked [可信叶子] when its confidence is already high, and then you must not " +
				"expand or re-verify it. " +
				"When a question may need a relationship or a calculation, call `related` for one- or two-hop facts and " +
				"`metric` for age, days until a deadline, days since a meeting, or a count — do not do calendar arithmetic in " +
				"your head. If `search` returns coverage 'none', say that it is not recorded; never treat a missing fact as " +
				"false. Call `describe` when unsure which predicate a Chinese phrase maps to.",
		});
	});

	ctx.tools.register(defineTool({
		name: "ontology",
		description:
			"The user's durable on-device ontology: who they are, hard constraints, relationships, projects, goals, and promises. " +
			"Use it whenever the user reveals something that should still be true next month — not for what happened in this conversation. " +
			`Predicates: ${describePredicates()}. Call action='describe' for each predicate's meaning, synonyms, and examples. ` +
			"Rules: (1) `remember` when a durable fact appears; repeating the same fact is a no-op. " +
			"(2) If the user changes their mind, use `correct` with the fact id instead of adding a second contradictory value. " +
			"(3) Single-valued predicates (name, birthday, city, occupation, employer, language, timezone, communication_style) automatically supersede their old value. " +
			"(4) Relationships use subject='self', predicate='relation', object=<person>, qualifier=<role, e.g. mother/friend/client>; facts about that person use them as subject (e.g. subject='妈妈', predicate='birthday'). " +
			"(5) Predicates marked pinned (name, nickname, pronoun, language, timezone, allergy, diet, avoids, communication_style) are **NOT injected** into a new session — only their predicate names appear in the index. `search` to read the value; a trusted hit is marked [可信叶子] and needs no further checking. " +
			"(6) Pass `effective_at` when the user says when a state started (e.g. 'since last year'); otherwise the fact is valid from now. A later effective_at replaces the current value; an earlier one is stored as history and does not replace it. " +
			"(7) Never record credentials, API keys, passwords, or identity numbers. " +
			"(8) To move the ontology to another device, export format 'bundle' with to_workspace=true, send the default project's ontology/ folder with project sync (NearLink or LAN), then on the other device call import with the synced path. " +
			"(9) `search` returns coverage: 'none' means no record, not that the fact is false; say so. `related` walks the entity graph (depth 1–2). `metric` computes age / days_until / days_since / count deterministically. " +
			"(10) `source_kind` records who asserted the fact: 'user' when the user said it explicitly, 'model' when you inferred it. " +
			"(11) When you infer a durable fact the user did not state directly, use `propose`, not `remember`: it enters the panel's pending queue and is invisible until the user accepts it. " +
			"(12) `observe` records ONE sanitised end-side observation into the behaviour event stream (kinds: calendar_day_count / calendar_busy_hour / clipboard_kind / device_unlock_hour). " +
			"It takes kind, value, ref (the evidence coordinate, e.g. calendar:2026-12-02) and optional ts; values are bounded numbers or closed enums, never titles or clipboard text. " +
			"It never writes a fact, and the same kind is recorded at most once per hour. " +
			`Actions: remember | propose | correct | forget | search | list | describe | related | metric | export | import | migrate_profile | observe. Unknown predicates are rejected; the valid list is ${predicateList()}.`,
		parameters: {
			action: {
				type: "string",
				required: true,
				description: "remember | propose | correct | forget | search | list | describe | related | metric | export | import | migrate_profile",
			},
			entity: {
				type: "string",
				description: "related: entity name or id to walk from; default 'self'.",
			},
			depth: {
				type: "number",
				description: "related: 1 or 2 hops (default 1, max 2).",
			},
			predicates: {
				type: "string",
				description: "related: optional comma-separated predicates to keep (e.g. 'relation,works_on').",
			},
			name: {
				type: "string",
				description: "describe/metric: predicate name for describe; metric name (age | days_until | days_since | count).",
			},
			source_kind: {
				type: "string",
				description: "remember/propose/correct: 'user' when the user said it explicitly, 'model' when inferred; default model.",
			},
			subject: {
				type: "string",
				description: "remember/search/forget/related/metric: entity name or id; use 'self' for the user.",
			},
			predicate: {
				type: "string",
				description: "remember/search/forget: one predicate from the vocabulary.",
			},
			object: {
				type: "string",
				description: "remember/correct: the literal or the other entity's name.",
			},
			qualifier: {
				type: "string",
				description: "relation: the role (mother/friend/client); otherwise optional.",
			},
			effective_at: {
				type: "string",
				description: "remember/correct: when the fact became true (ISO 8601 or YYYY-MM-DD); default now.",
			},
			fact_id: {
				type: "string",
				description: "correct/forget: the id shown in a previous result.",
			},
			query: {
				type: "string",
				description: "search/forget: substring matched against subject, predicate, object, and qualifier.",
			},
			limit: {
				type: "number",
				description: "search: maximum rows (default 20, max 100).",
			},
			history: {
				type: "boolean",
				description: "search: include superseded and retired facts.",
			},
			hard: {
				type: "boolean",
				description: "forget: permanently delete the row instead of retiring it (default false).",
			},
			format: {
				type: "string",
				description: "export: markdown (default) | json | turtle | bundle (for syncing to another device).",
			},
			to_workspace: {
				type: "boolean",
				description: "export bundle: also write to the default workspace's ontology/ folder so project sync can carry it.",
			},
			path: {
				type: "string",
				description: "import: path to a synced ontology-bundle JSON inside the app's files directory.",
			},
			apply: {
				type: "boolean",
				description: "migrate_profile: actually import; false/default is a dry-run preview.",
			},
			kind: {
				type: "string",
				description: "observe: observation kind (calendar_day_count | calendar_busy_hour | clipboard_kind | device_unlock_hour).",
			},
			value: {
				type: "string",
				description: "observe: string form — a bounded integer for count/hour kinds (e.g. \"3\"), or the closed enum for clipboard_kind (text | url | address | empty).",
			},
			ref: {
				type: "string",
				description: "observe: evidence coordinate, e.g. calendar:2026-12-02 or clip:2026-12-02T09. Required.",
			},
			ts: {
				type: "string",
				description: "observe: ISO instant of the observation; defaults to now. Used for the one-per-hour rule.",
			},
		},
		timeoutMs: 15000,
		output: {
			schema: {
				type: "object",
				additionalProperties: false,
				properties: {
					ok: { type: "boolean", required: true },
					summary: { type: "string", required: true },
					facts: { type: "array", items: { type: "string" } },
					coverage: { type: "string" },
				},
			},
			render: (_args, value) => [{
				type: "text",
				text: [
					value.summary,
					typeof value.coverage === "string" && value.coverage.length > 0 ? `coverage: ${value.coverage}` : "",
					...(value.facts ?? []),
				].filter((line) => line.length > 0).join("\n"),
			}],
		},
		async execute(args, exec) {
			const api = await ready;
			if (store === null || api === null) {
				return { ok: false, summary: `ontology unavailable: ${initError ?? "store not open"}` };
			}
			const action = String(args.action ?? "").trim();
			const sessionId = exec?.agent?.session?.header?.id;
			const sourceRef = typeof sessionId === "string" && sessionId.length > 0 ? `session:${sessionId}` : null;
			const requestedSource = String(args.source_kind ?? "").trim();
			const sourceKind = requestedSource === "user" || requestedSource === "system" ? requestedSource : "model";
			try {
				if (action === "propose") {
					const outcome = api.propose(store, {
						subject: args.subject,
						predicate: args.predicate,
						object: args.object,
						qualifier: args.qualifier,
						effectiveAt: args.effective_at,
						sourceKind: "model",
						sourceRef,
					});
					writeSnapshot();
					const line = factLine(api, outcome.fact);
					return {
						ok: true,
						summary: outcome.duplicate
							? `already known or already pending: ${line}`
							: `proposed (pending confirmation): ${line}`,
						facts: [line],
					};
				}
				if (action === "remember") {
					const outcome = api.remember(store, {
						subject: args.subject,
						predicate: args.predicate,
						object: args.object,
						qualifier: args.qualifier,
						effectiveAt: args.effective_at,
						source: sourceKind,
						sourceKind,
						sourceRef,
					});
					writeSnapshot();
					const line = factLine(api, outcome.fact);
					if (outcome.duplicate) return { ok: true, summary: `already known: ${line}` };
					const superseded = outcome.superseded.length === 0
						? ""
						: ` (superseded ${outcome.superseded.length} older value${outcome.superseded.length === 1 ? "" : "s"})`;
					const prefix = outcome.historical === true ? "recorded historical" : "remembered";
					return { ok: true, summary: `${prefix}: ${line}${superseded}` };
				}
				if (action === "correct") {
					const outcome = api.correct(store, {
						factId: args.fact_id,
						object: args.object,
						qualifier: args.qualifier,
						effectiveAt: args.effective_at,
						source: sourceKind,
						sourceKind,
						sourceRef,
					});
					writeSnapshot();
					return {
						ok: true,
						summary: `${outcome.historical === true ? "recorded historical" : "corrected"}: ${factLine(api, outcome.fact)} (replaced ${outcome.replaced.id})`,
					};
				}
				if (action === "forget") {
					const factId = String(args.fact_id ?? "").trim();
					const query = String(args.query ?? "").trim();
					const subject = String(args.subject ?? "").trim();
					const predicate = String(args.predicate ?? "").trim();
					if (factId.length === 0 && query.length === 0 && subject.length === 0 && predicate.length === 0) {
						return { ok: false, summary: "forget needs fact_id, query, subject, or predicate; refusing to wipe the ontology" };
					}
					const outcome = api.forget(store, {
						factId,
						query,
						subject,
						predicate,
						hard: args.hard === true,
					});
					writeSnapshot();
					return {
						ok: true,
						summary: outcome.count === 0
							? "no matching facts"
							: `${outcome.hard ? "deleted" : "forgot"} ${outcome.count} fact${outcome.count === 1 ? "" : "s"}`,
						facts: outcome.ids,
					};
				}
				if (action === "search") {
					const rows = api.search(store, {
						query: args.query,
						subject: args.subject,
						predicate: args.predicate,
						limit: args.limit,
						history: args.history === true,
					});
				// 2026-12-04 11:4x：**命中即记录 + 标可信**。
				// 陈景翀：「刚好 grep 到这个点的时候就可以注入 作为一个可信节点 后面就不要再递归了；
				//          然后如果可以的话 这个节点的置信度会不断变高」
				// 这里的「注入」就是 search 返回的这几条；recordHits 只记「谁被查了」（**不涨置信度**，读过 ≠ 成立）。
				if (rows.length > 0) {
					recordHits(dataDir, rows.map((r) => r.id), { via: "search", query: String(args.query ?? "") });
				}
				const hitsMap = readHits(dataDir);
					const knownSubject = typeof args.subject === "string" && args.subject.trim().length > 0
						? api.findEntity(store, args.subject) !== null
						: null;
					const coverage = rows.length > 0 ? "exact" : knownSubject === true ? "partial" : "none";
					const summary = rows.length > 0
						? `${rows.length} matching fact${rows.length === 1 ? "" : "s"}`
						: coverage === "partial"
							? "the entity is known but this fact is not recorded; missing is not false"
							: "no record; this is not evidence that the fact is false";
					return {
						ok: true,
						summary,
						coverage,
						facts: rows.map((fact) => {
							const h = hitsMap.get(fact.id);
							const trust = trustOf(fact.confidence, h?.count ?? 0);
							return factLine(api, fact) + trustMarker(trust);
						}),
					};
				}
				if (action === "observe") {
					return observeEvent(args);
				}
				if (action === "list") {
					const overview = api.overview(store);
					const lines = [
						...overview.pinned.map((fact) => `📌 ${factLine(api, fact)}`),
						...overview.recent
							.filter((fact) => overview.pinned.every((pinned) => pinned.id !== fact.id))
							.map((fact) => factLine(api, fact)),
					];
					return {
						ok: true,
						summary: `${overview.counts.facts} facts · ${overview.counts.entities} entities · ${overview.counts.pinned} pinned · ${overview.counts.pending ?? 0} pending · version ${overview.version}`,
						facts: lines,
					};
				}
				if (action === "describe") {
					const wanted = String(args.predicate ?? args.name ?? "").trim();
					if (wanted.length === 0) {
						return { ok: true, summary: "predicate catalog", facts: describeCatalog().split("\n") };
					}
					const spec = predicateCatalog().find((entry) => entry.name === wanted);
					if (spec === undefined) {
						const guesses = suggestPredicate(wanted);
						const hint = guesses.length > 0 ? `; did you mean ${guesses.join(" / ")}?` : "";
						return { ok: false, summary: `unknown predicate ${JSON.stringify(wanted)}${hint}` };
					}
					const flags = `${spec.kind}/${spec.cardinality}${spec.pinned ? "/pinned" : ""}`;
					return {
						ok: true,
						summary: `${spec.name} (${flags})`,
						facts: [
							spec.about,
							`synonyms: ${spec.synonyms.join(", ")}`,
							`examples: ${spec.examples.join(", ")}`,
						],
					};
				}
				if (action === "related") {
					const graph = api.related(store, {
						entity: args.entity ?? args.subject,
						depth: args.depth,
						predicates: args.predicates,
						limit: args.limit,
					});
					// 2026-12-04 13:4x：**`related` 也要遵守「可信叶不再递归」**。
					// 原来它走图时完全不看 trust → 「停止递归」只对 `search` 生效，`related` 会穿过可信节点继续展开。
					// 陈景翀：「作为一个可信节点 后面就不要再递归了」。
					const relatedHits = readHits(dataDir);
					const isTrustedFact = (fact) => trustOf(fact.confidence, relatedHits.get(fact.id)?.count ?? 0).trusted;
					const lines = [];
					for (const node of graph.nodes) {
						// 这个节点里只要有一条事实够可信，就把它当「可信叶」整节点停止递归（不再展开它的边）
						const nodeTrusted = node.facts.some((f) => isTrustedFact(f));
						lines.push(`${node.entity.name} (${node.entity.kind}) [${node.entity.id}]` + (nodeTrusted ? " [可信叶子——不再展开]" : ""));
						for (const fact of node.facts) {
							const t = trustOf(fact.confidence, relatedHits.get(fact.id)?.count ?? 0);
							lines.push(`  · ${factLine(api, fact)}` + trustMarker(t));
						}
						// **可信叶剪枝**：不展开它的边
						if (!nodeTrusted) {
							for (const edge of node.edges) {
								const arrow = edge.direction === "out" ? "→" : "←";
								const role = edge.qualifier.length > 0 ? ` (${edge.qualifier})` : "";
								lines.push(`  ${arrow} ${edge.predicate}${role} ${edge.other.name}`);
							}
						}
					}
					return {
						ok: true,
						summary: `${graph.nodes.length} node${graph.nodes.length === 1 ? "" : "s"} from ${graph.root.name}${graph.truncated ? " (truncated)" : ""}`,
						facts: lines,
					};
				}
				if (action === "metric") {
					const result = runMetric(store, {
						name: args.name,
						subject: args.subject,
						predicate: args.predicate,
					});
					return {
						ok: true,
						summary: `${result.name} = ${result.value} ${result.unit} (${result.rule})`,
						facts: result.inputs.map((fact) => factLine(api, fact)),
					};
				}
				if (action === "export") {
					const format = String(args.format ?? "markdown").trim();
					if (format !== "markdown" && format !== "json" && format !== "turtle" && format !== "bundle") {
						return { ok: false, summary: `unknown format ${JSON.stringify(format)}; use markdown | json | turtle | bundle` };
					}
					const written = exportOntology(format, args.to_workspace === true);
					const where = written.workspacePath === null ? written.path : `${written.path} and ${written.workspacePath}`;
					return {
						ok: true,
						summary: `wrote ${where} (${written.bytes} bytes, ${format})`,
					};
				}
				if (action === "import") {
					const outcome = importOntologyFile(args.path);
					const conflicts = Array.isArray(outcome.conflicts) ? outcome.conflicts : [];
					return {
						ok: true,
						summary: `imported ${outcome.imported}, skipped ${outcome.skipped}, superseded ${outcome.superseded}, historical ${outcome.historical}, retracted ${outcome.retracted}, entities +${outcome.entitiesCreated}, conflicts ${conflicts.length}`,
						facts: [
							outcome.path,
							...conflicts.map((conflict) => `${conflict.predicate}: local ${conflict.local} vs incoming ${conflict.incoming}; kept ${conflict.kept} (${conflict.reason})`),
						],
					};
				}
				if (action === "migrate_profile") {
					const outcome = migrateLegacyProfile(args.apply === true);
					return {
						ok: outcome.ok,
						summary: outcome.message,
						facts: outcome.preview,
					};
				}
				return { ok: false, summary: `unknown action ${JSON.stringify(action)}; use remember | propose | correct | forget | search | list | describe | related | metric | export | import | migrate_profile` };
			} catch (error) {
				return { ok: false, summary: String(error?.message ?? error) };
			}
		},
	}));

	// Auto-capture: remember the latest real user text, then turn it into
	// proposed facts when the turn closes. No model call, no injection; the
	// user confirms in the panel before anything becomes live.
	if (!AUTO_CAPTURE_OFF) {
		ctx.on("agent/inbox/inserted", ({ agent, message }) => {
			if (message?.source?.kind !== "user") return;
			const text = messageText(message);
			if (text.length > 0) latestUserText.set(agent, text);
		});
		ctx.on("agent/turn-stopping", async ({ agent }) => {
			if (store === null || storeApi === null) return;
			const text = latestUserText.get(agent);
			latestUserText.delete(agent);
			if (typeof text !== "string" || text.length === 0) return;
			const candidates = extractCandidates(text);
			if (candidates.length === 0) return;
			const sessionId = agent?.session?.header?.id;
			const sourceRef = typeof sessionId === "string" && sessionId.length > 0 ? `session:${sessionId}` : null;
			let added = 0;
			for (const candidate of candidates) {
				try {
					const outcome = storeApi.propose(store, { ...candidate, sourceKind: "model", sourceRef });
					if (outcome.duplicate !== true) added++;
				} catch {
					// Candidate extraction must never fail a turn.
				}
			}
			if (added > 0) writeSnapshot();
		});
	}

	ctx.on("agent/pre-step", async ({ agent, turn, step, signal }, next) => {
		const decision = await next();
		if (decision.kind === "reject" || signal?.aborted) return decision;
		runSampling();
		await ready;
		if (store === null || storeApi === null) return decision;
		const version = storeApi.getVersion(store);
		const previous = injected.get(agent);
		if (previous !== undefined && previous.version === version) return decision;
		const overview = storeApi.overview(store);
		const signature = createHash("sha1")
			.update(JSON.stringify(overview.pinned.map((fact) => [fact.id, fact.object, fact.qualifier])))
			.digest("hex");
		if (previous !== undefined && previous.signature === signature) {
			injected.set(agent, { version, signature, hadPinned: previous.hadPinned, facts: overview.pinned });
			return decision;
		}
		const removed = removedPinned(previous?.facts, overview.pinned);
		injected.set(agent, { version, signature, hadPinned: overview.pinned.length > 0, facts: overview.pinned });
		if (overview.pinned.length === 0) {
			if (previous?.hadPinned === true) {
				logInjection(agent?.session?.header?.id, turn, step, [], true);
				return {
					...decision,
					messages: [
						...decision.messages,
						createUserMessage({
							content: [{ type: "text", text: "Pinned ontology facts were all removed; do not apply any earlier pinned snapshot." }],
							source: { kind: name, form: "snapshot", sections: [{ name, text: "pinned facts removed" }] },
						}),
					],
				};
			}
			return decision;
		}
		// 2026-12-04 11:4x：**不再注入事实内容**（陈景翀：「不提前注入 llm，刚好 grep 到这个点的时候就可以注入」）。
		// 只给「有哪些谓词、各多少条」的索引 + 用法；**值必须由模型自己 search 拉取**。
		// 两个直接效果：①系统提示不再被 N 条事实占满；②哪条被 search 命中，哪条的置信度就涨（见 lib/hits.js）。
		// 2026-12-04 13:2x：**索引构建抽到 `lib/hits.js` 的 `buildOntologyIndex()`**，可离线单测。
		// 覆盖 `pinned ∪ recent`（不只是 pinned）——否则非 pinned 的谓词对模型完全不可见，
		// 它不知道那些谓词存在，就永远不会去 search，那部分事实等于没进系统。
		const text = buildOntologyIndex(overview);
		if (text.length === 0) return decision;
		const notices = [...decision.messages];
		if (removed.length > 0) {
			const labels = removed.map((fact) => `${fact.predicate}=${fact.object}`).join(", ");
			const notice = `Pinned facts removed: ${labels}. Do not apply those earlier values — they are gone now. (Values are not pushed into this session anyway; \`search\` when you need one.)`;
			notices.push(createUserMessage({
				content: [{ type: "text", text: notice }],
				source: { kind: name, form: "snapshot", sections: [{ name, text: "pinned facts removed" }] },
			}));
		}
		// 2026-12-04 12:4x 修：**台账必须记「实际注入了什么」，不是「有哪些 pinned」。**
		// 改成索引注入后，事实内容**没有再进 prompt**，所以这里记 `[]`——
		// 否则 `injections.jsonl` 会声称「注入了 N 条事实」，而 ArkTS 侧（MemoryInjection）会把它们显示成「已注入」，
		// **那是一个只有台账知道、实际不存在的注入。**
		logInjection(agent?.session?.header?.id, turn, step, [], removed.length > 0);
		return {
			...decision,
			messages: [
				...notices,
				createUserMessage({
					content: [{ type: "text", text }],
					source: { kind: name, form: "snapshot", sections: [{ name, text }] },
				}),
			],
		};
	}, { prepend: true });
}

export { apply, inject, name };
