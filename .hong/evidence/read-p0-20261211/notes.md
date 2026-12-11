# 跨应用读取 P0 · 真机验收（2026-12-11）

> 设备：旧平板 MLR-AL00 / tablet / API 26 / OpenHarmony-7.0.0.111（序列号按 `AGENTS.md` §8.5 记作 `<serial>`）。
> 代码锚：本轮工作区（`@ohos/dsh-tool-system` 从 8 工具扩到 12；`HostBridge.ets` 新增 4 个读方法）；
> 部署方式 `bash scripts/hong-deploy-test.sh <serial>`（重打 payload → deploy → 还原 zip）。
> 设备侧 boot 锚：`2026-12-11T09:31:59.458Z` `[boot-report] tools(44)`（新工具在列），App pid **22906**。

## 0. 一句话

四条读路径全部真机打通：**文件选择器 / 图库选择器 / Download 目录列举 / Download 单文件读取**。
数据流是「用户选中或授权 → ArkTS 复制进 `<filesDir>/imports/<批次>/` → dsh `read`/`read_image` 读」，
每次都进 `dsh-home/brain/audit/system-actions.jsonl`。

## 1. 验收矩阵（审计台账原文）

| 工具 | 调用参数 | 结果 | 审计行（`audit-new-build.jsonl` 等） |
|---|---|---|---|
| `sys_userfile_list` | `{scope:"download", limit:5, suffix:""}` | **PASS**（ms=8 首次；新构建 ms=11） | `{"at":"2026-12-11T09:28:25.404Z",...,"ok":true,"ms":8}` |
| `sys_userfile_read` | `{scope:"download", name:"hong-read-test.txt"}` | **PASS**（51 B 原文回读） | `{"at":"2026-12-11T09:32:27.085Z",...,"ok":true,"ms":11}` |
| `sys_file_pick` | `{suffixes:"", max:1}` | **PASS**（选择器 40.6 s，导入 51 B 文本） | `{"at":"2026-12-11T09:29:45.508Z",...,"ok":true,"ms":40596}` |
| `sys_photo_pick` | `{max:1}` | **PASS**（图库选择器 19.1 s，导入 jpg） | `{"at":"2026-12-11T09:30:22.982Z",...,"ok":true,"ms":19121}` |

导入目录（设备侧）：

```
imports/20261211-172845-userfile-f0f41fd4/hong-read-test.txt                     # userfile_read 复制（51 B）
imports/20261211-172945-file-2963bf30/hong-read-test.txt                         # 文件选择器导入（51 B）
imports/20261211-173022-photo-0bc04ac5/screenshot_20261211_140111_com.qtepp.harmonygo.jpg   # 图库选择器导入
```

## 2. 关键实测（含踩坑，不美化）

1. **系统权限弹窗真的弹了**：首次 `sys_userfile_list` 触发
   「允许" HarmonyGo "访问你的"下载"文件夹？」；点「允许」后 hilog
   `handle ClickIntent, grantState: ALLOW, group: DOWNLOAD_DIRECTORY`、
   `permission: ohos.permission.READ_WRITE_DOWNLOAD_DIRECTORY, opt: GRANT, result: 1`。
2. **授权生效慢半拍（已加固）**：点允许后同一秒的 list 报 `Operation not permitted`（`ok:false`），
   约 20 秒后重试即成功。已在 `HostBridge` 对 list/stat/copy 做 **3 × 250ms 有界重试**，
   避免「第一次授权 → 一次假失败」；本轮真机验证的是「重试后成功」（首次授权时序未再复现，边界如实记）。
3. **`danger-full-access` 档位的审批语义**：本机 `DSH_PERMISSION_MODE=danger-full-access`，
   dsh 的审批策略是 `never`——任何 `approval.request` 被立刻判 `rejected`（实测两次
   `SYS_DENIED ... (rejected)`，ms=2）。读工具改为**该档位不再走审批 seam**（由系统权限弹窗/选择器
   作为用户在场证明），其它档位仍每次弹审批卡；json 里带 `approval:"skipped(danger-full-access)"`。
   这是「档位即授权策略」的口径，写进 docs/OS-INTEGRATION.md §12。
4. **图库不是全库扫描**：`READ_IMAGEVIDEO` 是 `system_basic`（三方拿不到），
   所以照片只能走 `PhotoViewPicker`（用户选中的那张才有临时授权）；实测选中一张截图并导入成功。
5. **测试资料从哪儿来**：Download 目录 shell 不可写（仅 `file_manager` 组 x 权限），
   但 `hdc file send` 走特权 daemon 可写——`hong-read-test.txt` 是这么放进去的；
   验证后保留（51 B 测试文件，无敏感内容）。

## 3. 可复跑命令（序列号已替换）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
S=<serial>
F=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files

# 设备侧资料：往 Download 放一份 51 B 测试文本（daemon 特权写）
printf 'hong-read-test 2026-12-11 hello from hdc file send\n' > /tmp/hong-read-test.txt
$HDC -t $S file send /tmp/hong-read-test.txt /storage/media/100/local/files/Docs/Download/hong-read-test.txt

# 起一轮：通过卡片 want 自动发送（from=widget → autoSend）
$HDC -t $S shell "aa start -a EntryAbility -b com.qtepp.harmonygo --ps from widget --ps quickAskText '调用 sys_userfile_list 读下载目录'"

# 看结果：审计台账 + 导入目录 + 组件状态
$HDC -t $S shell "tail -5 $F/dsh-home/brain/audit/system-actions.jsonl"
$HDC -t $S shell "find $F/imports -maxdepth 2 -type f"
$HDC -t $S shell "cat $F/dsh-home/widget/state.json"
```

文件选择器/图库选择器是系统 UI：按 `uitest dumpLayout` 的文本/坐标点「浏览 → 我的平板 → Download →
hong-read-test.txt → 完成」/「第一张图 → 完成」（本轮实测坐标见
`file-picker-browse-layout.json`、`file-picker-download-layout.json`、`photo-picker-layout.json`）。

## 4. 本目录证据清单

| 文件 | 内容 |
|---|---|
| `boot.txt` | `[boot-report] tools(44)`（新工具在列） |
| `audit-tail.jsonl` / `audit-new-build.jsonl` | 审计台账原文（4 条成功 + 早期 EPERM/rejected 失败对照） |
| `imports.txt` / `imports-ls.txt` | 导入目录与批次的设备侧清单 |
| `chat-table-layout.json` | list 结果在聊天里的表格（名称/大小/修改时间） |
| `file-picker-*.json` | 文件选择器「浏览 → 我的平板 → Download」布局 |
| `photo-picker-layout.json` | 图库选择器布局（安全访问图库/拍照/网格） |
| `final-chat.jpeg` / `final-chat-layout.json` | 最终对话截图与布局（含读回原文的代码块） |

## 5. 未验 / 边界（诚实）

- **首次授权那一拍**：加了重试但没在「权限重置后的第一次」复现验证（没找到不擦数据的撤销入口）。
- **Documents 目录**：设备上 `Documents` 为空，只验了 Download；同一 handler 的另一个 scope 未真机跑。
- **相册格式**：导入的是设备截图（jpg）。HEIC/BMP 原样复制后 `read_image` 能否解码未验。
- **联系人 picker 增强**（phones/emails）：本机通讯录无用户联系人，未造数据重验；回归口径沿用
  2026-11-30 的 contact.pick PASS 证据。
- **审批卡路径**：本机在 `danger-full-access`，审批被 dsh 自动关闭，所以「workspace-write 档位下弹卡」
  本轮未真机复验（代码路径与 `sys_clipboard_read` 同一条）。
