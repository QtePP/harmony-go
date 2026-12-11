# 卡片端到端闸

- 时间：2026-12-03T17:12:47.332Z
- 设备：MLR-AL00（序列号不落证据）
- 覆盖：91%（PASS 10 / FAIL 0 / UNVERIFIED 1），阈值 60%
- 退出码：0（0 绿 / 1 有 FAIL / 2 无设备 / 3 覆盖不足）

| 检查 | 段 | 结果 | 详情 |
|---|---|---|---|
| scene-schema | 采集 | PASS | 9 块齐全，schema 合法，ts=2026-12-03T17:12:23.346Z（0 分钟前） |
| scene-history | 采集 | PASS | 历史 120 行，最近 20 行 schema 稳定、无同秒重复 |
| scene-freshness | 采集 | PASS | 采集在跑：最近一点 0 分钟前 |
| aggregate-consistency | 聚合 | PASS | 「过去 1 小时：一直待着，在家，可能睡了，Wi-Fi，电量 99%→充电，最长连续 15 分钟」可由窗口内 24 个样本重算（运动=still 88%，电量最低=99%，时长=15 分钟） |
| snapshot-shape | 快照 | PASS | status=idle，memoryCount=2，内容更新于 6 分钟前 |
| push-chain | 推送 | PASS | 内容写入后 10ms 内推送到 2 张卡 |
| projection | 投影 | PASS | 只有白名单键（memoryCount=2, name=陈景翀） |
| projection-count | 投影 | PASS | 计数一致：memoryCount=2 |
| card-face | 卡面 | UNVERIFIED | 当前屏/负一屏/主页 3 页都没找到卡片页——若卡片在负一屏，dumpLayout 看不到（平台限制，实测）；放主页可机器验，或截图人工核 |
| privacy-scan | 隐私 | PASS | 扫描 11 段文本 × 1 个禁用值：0 命中（含卡面） |
| tap-back | 回流 | PASS | 有 43 次从卡片打开；卡片打开占比 15%，每次刷新 61%（分母是上界） |

PASS
