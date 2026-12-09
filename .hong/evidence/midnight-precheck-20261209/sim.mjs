// 跨午夜判据的离线时序模拟——用**设备上正在跑的字节**（deployed/*.js，sha256 与本文件 hash 段同源）
// 跑 sampleDeviceState 的真实决策，证明 §4③ 的「首个桶 ref」在两种时序下分别会是什么。
//
// 为什么不是复写逻辑：deployed/ 里的 observe.js/sampler.js/scene-observe.js 是从设备
//   /data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/profiles/ohos/node_modules/@ohos/dsh-ontology/
// 原样 recv 下来的，sha256 与设备 `sha256sum` 逐字节一致（见 SHA256.txt）。
import { sampleDeviceState } from "./deployed/sampler.js";

const FILE_2203 = [
	"# 设备当前状态（HarmonyGo 写入；启动时与前台每 5 分钟按需刷新）",
	"",
	"- 时间：2026-12-09 22:23",
	"- 剪贴板：（空）",
	"- 今天的日程：无",
	"",
].join("\n");

const FILE_2353 = FILE_2203.replace("2026-12-09 22:23", "2026-12-09 23:53");
const FILE_0003 = FILE_2203.replace("2026-12-09 22:23", "2026-12-10 00:03");

const at = (m, d, hh, mm, ss = 0) => new Date(2026, m - 1, d, hh, mm, ss).getTime();

const results = [];
function run(name, { now, lastBucket, text }) {
	const recorded = [];
	const result = sampleDeviceState({
		now,
		lastBucket,
		readDeviceState: () => text,
		record: (obs) => recorded.push(obs),
	});
	results.push({ name, now: new Date(now).toISOString(), result, recorded });
	const obs = recorded[0] ?? null;
	console.log(
		`${name}\n  now=${new Date(now).toString().slice(0, 33)} lastBucket=${lastBucket}\n` +
			`  → ${JSON.stringify(result)}${obs ? `\n  obs: ref=${obs.ref} value=${JSON.stringify(obs.value)}` : ""}`,
	);
}

// 1) 今晚 22:49 的真实形状（对照：设备 22:19/22:49 的 turn；22:49 时 last-sample 为 22:19 写的 T22）
run("A 今晚 22:49（源快照 22:23，同一天）", {
	now: at(12, 9, 22, 49, 39),
	lastBucket: "2026-12-9T21",
	text: FILE_2203,
});

// 2) 23:19 的 turn（源快照仍是 22:53——23:23 的 interval 刷新还没到）
run("B 今晚 23:19（源快照 22:53，同一天）", {
	now: at(12, 9, 23, 19, 39),
	lastBucket: "2026-12-9T22",
	text: FILE_2203.replace("2026-12-09 22:23", "2026-12-09 22:53"),
});

// 3) 跨午夜「刷新成功」：00:03 的 5 分钟 interval 用 stale_day 刷出 12-10 00:03；00:19 的 turn 采样
run("C 12-10 00:19（源快照 00:03，已跨日刷新）", {
	now: at(12, 10, 0, 19, 39),
	lastBucket: "2026-12-9T23",
	text: FILE_0003,
});

// 4) 跨午夜「刷新未发生」：源快照仍是 12-09 23:53 → 必须 fail-closed，不许记成 12-10 的 0
run("D 12-10 00:19（源快照 23:53，未刷新）", {
	now: at(12, 10, 0, 19, 39),
	lastBucket: "2026-12-9T23",
	text: FILE_2353,
});

// 5) 同一小时第二个 turn（00:49）必须 same_hour 跳过——「首个桶」只有一个
run("E 12-10 00:49（同小时第二拍）", {
	now: at(12, 10, 0, 49, 39),
	lastBucket: "2026-12-10T0",
	text: FILE_0003,
});

// ---- 断言：判据等价物 ----
const [A, B, C, D, E] = results;
const checks = [
	["A 记录 ref=calendar:2026-12-09", A.result.recorded === true && A.recorded[0]?.ref === "calendar:2026-12-09"],
	["B 记录 ref=calendar:2026-12-09", B.result.recorded === true && B.recorded[0]?.ref === "calendar:2026-12-09"],
	["C 记录 ref=calendar:2026-12-10（§4③ 核心判据）", C.result.recorded === true && C.recorded[0]?.ref === "calendar:2026-12-10"],
	["C 记录 value=0（无日程不是读不到）", C.recorded[0]?.value === 0],
	["C 无 srcTime（部署版契约：srcTime 未上线，部署后才要求 srcTime≠ts）", C.recorded[0]?.srcTime === undefined],
	["D fail-closed reason=stale_source，不产生观测", D.result.recorded === false && D.result.reason === "stale_source" && D.recorded.length === 0],
	["E same_hour 跳过（首桶唯一）", E.result.recorded === false && E.result.reason === "same_hour" && E.recorded.length === 0],
];

let failed = 0;
console.log("\n--- 断言 ---");
for (const [name, ok] of checks) {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failed += 1;
}
console.log(`\n${checks.length - failed}/${checks.length} 断言通过`);
process.exit(failed === 0 ? 0 : 1);
