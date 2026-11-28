# 开源就绪度（Open-Source Readiness）

> 目的：把这个仓库整理成**「一个陌生评审者能在 30 分钟内判断该不该接受」**的形态，并明确
> 它进入开源鸿蒙生态的几条路各卡在哪。评分口径只有三档：**有** / **部分** / **缺**。
> 打分日期 2026-11-28，基线 `v1.1.0`（`AppScope/app.json5` `versionName`）。
> 复核：`node scripts/check-oss-hygiene.mjs --verbose`（不需要 DevEco、设备或签名）。

## 0. 先说结论

- **社区里没有 HarmonyGo 的 SIG**（`openharmony/community` 的 `sig/` 73 个目录、`sigs_list.toml`
  70 条 `[[sig]]` 逐条核过；孵化组织 `OpenHarmony-SIG` 433 个仓也没有 `harmony-go`）。
- **本仓库的「文件层面」已经基本就绪**：LICENSE / CONTRIBUTING / CoC / GOVERNANCE / SECURITY /
  TRADEMARK / CHANGELOG / 第三方声明 / Issue 与 PR 模板 / CI 全在。
- **真正缺的不是文件，是「共同体证据」**：独立维护者、外部贡献者、英文安装路径、SPDX 头、
  以及一条不依赖 DevEco 的构建复现路径。这四项决定评审者信不信「有人接着维护」。

## 1. 进入生态的三条路径

三条路的**材料高度重叠**（README / LICENSE / 第三方声明 / 2 名以上 Committer / 共建任务），
差别在**谁点头**和**第一步投给谁**。

| | 路径 A：自建 SIG | 路径 B：挂靠已有 SIG | 路径 C：孵化仓 + 市场上架 |
|---|---|---|---|
| **形态** | `sig_harmonygo`，社区一级组织 | 作为既有 SIG 下的项目/共建任务 | `OpenHarmony-SIG/harmony-go` 孵化仓；应用侧走 AGC |
| **入口** | PMC 例会（[议题表](https://shimo.im/sheets/16q8xyRaR9creOq7/MODOC)）+ `community` 仓 PR | SIG 例会 + 邮件列表（`sig_ai_model@openharmony.io`，Leader 候鹏飞 `houpengfei@openvalley.net`） | 架构 SIG 新建仓议题 → 电子流 `dcp.openharmony.cn`「SIG管理 → SIG仓申请」；上架走 AppGallery Connect |
| **材料** | SIG 章程（`openharmony_sig_template.pptx`）、目标与范围、Leader/Committer 名单、共建任务表、**PMC 会议纪要** | 一页范围说明 + 与 SIG 现有项目的边界 + 承接的共建任务（企业身份需 1 项任务 / 2 人） | 仓库评审模板（新增仓）、README + LICENSE + 第三方声明、**≥2 名 Committer**（交叉检视硬要求） |
| **卡在谁手里** | PMC（要方向唯一性 + 至少 2–3 个有共同兴趣的发起方） | 该 SIG Leader → PMC 报备 | 架构 SIG 评审 → QA SIG 孵化准出 |
| **第一步** | 先找 2 个共建单位，再向 PMC 提「拟成立 sig_harmonygo」议题 | **今天就发一封加入邮件**，认领一项 MCP/Agent 方向的共建任务 | 提「新建 sig 孵化仓：harmony-go」议题（`deveco_harness` 是同类先例：它没开 SIG，直接是 SIG 组织下的仓） |
| **现实判断** | 难：按 README 的硬条件「能最终转化为 OpenHarmony 新增部件和子项目」，外壳 + 插件 SDK 还够不上 | **最省力**：材料我们基本都有，缺的是「有人愿意一起承接」 | 中：仓库形态已达标，缺 2 名外部 Committer |

> 市场那条与 SIG 无关，可并行：AGC 上架要企业开发者账号 + 软著，与代码开源互不阻塞。
> 参考：[`sig/README.md`](https://gitcode.com/openharmony/community/blob/master/sig/README.md)、
> [`sig_ai_model` 章程](https://gitcode.com/openharmony/community/blob/master/sig/sig_ai_model/sig_ai_model_cn.md)、
> [`zh/pmc.md`](https://gitcode.com/openharmony/community/blob/master/zh/pmc.md)。

## 2. 逐项打分

| # | 项 | 状态 | 证据 | 缺口 |
|---|---|---|---|---|
| 1 | README（中英） | **部分** | `README.md` 522 行，双语内嵌（`<details>` 英文段），含真机截图与能力表 | 英文段只有定位与架构，**没有安装/构建步骤**；无独立 `README_EN.md`，英文读者拿不到可执行路径 |
| 2 | LICENSE | **有** | `LICENSE` MIT，`Copyright (c) 2026 QtePP` | — |
| 3 | CONTRIBUTING | **有** | `CONTRIBUTING.md` 142 行：环境、提交前必做、载荷三段验证、代码约定、安全红线、DCO | — |
| 4 | CODE_OF_CONDUCT | **有** | `CODE_OF_CONDUCT.md` 42 行 | 未写明举报渠道的响应时限（低优先） |
| 5 | DCO / CLA 说明 | **有** | `GOVERNANCE.md` §Contribution license + `CONTRIBUTING.md` §DCO + 新增 `.github/DCO.txt`（DCO 1.1 全文）；**不用 CLA** | 无 CI 强制 sign-off（评审时人工核；见 §4 第 6 条） |
| 6 | CI | **部分** | `payload.yml`（`host/**` 变更跑 14 套插件单测 + `--dump-config`）、`release.yml`（载荷 + SBOM）、新增 `hygiene.yml` | **没有 ArkTS / hvigor / 设备门禁**——需要 DevEco Studio 与华为账号，GitHub runner 上不存在。这是平台事实，不是疏漏 |
| 7 | 代码规范 | **有（分散）** | `code-linter.json5` + `CONTRIBUTING.md` §代码约定（`@Observed` 语义、禁 `#private`、注释写「为什么」、提交信息祈使句） | 无独立 `docs/CODE-STYLE.md`；规范靠 CONTRIBUTING 一节承载 |
| 8 | Issue / PR 模板 | **有** | `bug_report.md`（要设备型号/API/日志命令）、`feature_request.md`（先问平台可行性）、`PULL_REQUEST_TEMPLATE.md`（ArkTS/构建/真机/DCO 勾选）、新增 `config.yml`（安全漏洞走私密通道） | 无「插件提案」与「文档问题」模板（低优先） |
| 9 | 发布说明 | **有** | `CHANGELOG.md` 465 行，Keep a Changelog + SemVer，`[Unreleased]` 分区；tag `v1.0.0` / `v1.1.0`；`release.yml` 按 tag 发载荷与 SBOM | — |
| 10 | 治理 | **有** | `GOVERNANCE.md`：BDFL + Maintainer + Contributor、48h lazy consensus、RFC 流程、`docs/rfcs/0000-template.md` | Maintainer 目前 0 人（只有 BDFL），见 §4 第 1 条 |
| 11 | 商标 | **有** | `TRADEMARK.md`：MIT 不授予名称与 Logo，修改版分发需换名换图标 | — |
| 12 | 安全策略 | **有** | `SECURITY.md` 74 行：私密报告、支持版本、响应预期 | 无 `security.txt`（可选） |
| 13 | 第三方合规 | **有** | `THIRD-PARTY-NOTICES.md`（642 个唯一包，许可分布表 + LGPL/MPL 单列）、`THIRD-PARTY-MANIFEST.txt`、`scripts/generate-sbom.mjs`（CycloneDX） | SBOM 产物**有意不入库**（release asset）；LGPL-3.0 那 1 个包的动态链接说明可再写一段 |
| 14 | 文档 | **有** | `docs/` 35 篇设计文档 + 落地页 `docs/index.html` + 架构/协议/插件 SDK/构建/排障 | — |
| 15 | 插件 SDK | **有** | `docs/PLUGIN-SDK.md`：`@ohos/dsh-*` 三段式、`defineTool` 契约、平台红线、载荷树内测试 | 无最小可运行示例仓（示例散在 `host/profile-ohos/`） |
| 16 | 分支/版本策略 | **部分** | SemVer 与「`v1.x` 不破插件契约」写在 `GOVERNANCE.md` | 未写分支模型（当前实际是 `main` 直推 + tag 发布） |
| 17 | 可复现构建 | **部分** | `assemble-payload.mjs` 钉 `PINNED_DSH_VERSION`（0.2.2-rc.5）、`--ignore-scripts`、`fetch-payload.sh` 校验 sha256 | HAP 必须本机 DevEco + 签名；无 devcontainer / 无「一条命令装出载荷」的 CI 产物 |
| 18 | 国际化 | **部分** | README 双语；`docs/` 全中文；`GOVERNANCE`/`SECURITY`/`TRADEMARK` 英文 | 混排无统一约定，英文读者进 `docs/` 即断 |
| 19 | 贡献者名单 | **缺** | — | 无 `CONTRIBUTORS.md` / `AUTHORS`；对外部贡献者无署名出口 |
| 20 | 源码 SPDX 头 | **缺** | 76 个 `.ets` + 22 个 `host/` JS，`SPDX-License-Identifier` 命中 0 | 合规上非必须（LICENSE 已覆盖），但企业法务扫描会问 |

**合计**：有 13 项、部分 5 项、缺 2 项。

## 3. 这次补了什么

| 文件 | 作用 |
|---|---|
| `scripts/check-oss-hygiene.mjs` | 一条不依赖 DevEco 的卫生门禁：必需文件齐全、密钥/签名/构建产物不入库、疑似密钥形状扫描、单文件 20MB 上限、入口文档相对链接可达 |
| `.github/workflows/hygiene.yml` | 上面那条门禁跑在**每次 push 与 PR**（`payload.yml` 只在 `host/**` 变更时触发，覆盖不到 README 烂链） |
| `.github/DCO.txt` | DCO 1.1 全文。此前只在 `GOVERNANCE.md` 里引用链接，评审者要跳外站才能读到条款 |
| `.github/ISSUE_TEMPLATE/config.yml` | 三个「走错门」出口：安全漏洞走私密 advisory、构建问题先看 `BUILD.md`、写插件先看 `PLUGIN-SDK.md` |
| `docs/OPEN-SOURCE-READINESS.md` | 本文 |

门禁第一次跑就抓到的真实问题：`scripts/check-oss-hygiene.mjs` 对 `README.md` 的相对链接做存在性
校验，`docs/images/screens/*.jpg` 等资产必须真实存在——这类断链在 35 篇文档里最容易悄悄发生。

## 4. 还缺什么（按性价比排序）

| # | 缺口 | 怎么补 | 工作量 | 卡在谁 |
|---|---|---|---|---|
| 1 | **Maintainer 为 0** | 邀请 1–2 名有真机经验的人进 `CODEOWNERS` 与 `GOVERNANCE.md` | 0.5d + 人 | 需要人，不是代码 |
| 2 | **英文安装路径** | README 英文段补「Requirements / Build / Run」三小节，或拆 `README_EN.md` 并在顶部互链 | 0.5d | 无 |
| 3 | **SPDX 头** | `find entry/src host scripts -name '*.ets' -o -name '*.mjs'` 批量插 `// SPDX-License-Identifier: MIT`，再跑 `bash scripts/test.sh arkts` | 1d（98 文件） | 无，但会污染一次 diff |
| 4 | **CONTRIBUTORS.md** | 列已合入的贡献者（含 issue 报告者），并在 PR 模板加一行「新贡献者会被加入」 | 0.2d | 无 |
| 5 | **DCO CI 强制** | `hygiene.yml` 加一步：PR 里每个 commit 必须带 `Signed-off-by: <email>` | 0.3d | 无（但会误伤 squash merge，需要 allowlist） |
| 6 | **插件最小示例** | `examples/hello-tool/`：一个 `@ohos/dsh-*` 包 + patch 行 + 测试，能在载荷树内跑通 | 1d | 无 |
| 7 | **可复现载荷产物** | `release.yml` 已能产 SBOM；再加一个 workflow 产出 `dsh-payload.zip` + sha256（`--skip-pack` 之外的全量） | 0.5d | runner 时间 45min 上限 |
| 8 | **分支模型说明** | `GOVERNANCE.md` 加一节：`main` 直推、tag 发布、hotfix 走 `release/x.y` | 0.2d | 无 |

**明确不做**（与 [`OPEN-SOURCE-STRATEGY.md`](OPEN-SOURCE-STRATEGY.md) 一致）：不引入 CLA、不做
插件市场托管、不做双周发版节奏、不为「看起来规范」加空壳 `docs/CODE-STYLE.md`。

## 5. 复核

```bash
node scripts/check-oss-hygiene.mjs --verbose   # 本文件 §3 的门禁
bash scripts/test.sh arkts                     # ArkTS 静态检查（需 DevEco ≥ 1.3.10）
bash scripts/test.sh unit                      # 载荷插件 14 套（需先 assemble-payload）
```

三项全绿即「文件层面就绪」；§4 的 8 条全部清掉才谈得上「共同体层面就绪」。
