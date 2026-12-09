#!/usr/bin/env python3
"""行为流信息量审计 —— 可复跑。用法：python3 analyze.py（本目录内，需 events.jsonl / scene-events.jsonl）"""
import json, collections, datetime, math

E = [json.loads(l) for l in open('events.jsonl') if l.strip()]
S = [json.loads(l) for l in open('scene-events.jsonl') if l.strip()]

def local(ts):
    return datetime.datetime.fromisoformat(ts.replace('Z', '+00:00')).replace(tzinfo=None) + datetime.timedelta(hours=8)

print('=== 1. 观测流值分布（信息量） ===')
for kind in ('calendar_day_count', 'scene_state'):
    vals = collections.Counter(str(r['value']) for r in E if r['kind'] == kind)
    n = sum(vals.values())
    H = -sum((v/n)*math.log2(v/n) for v in vals.values()) if n else 0.0
    print(f'{kind}: n={n} values={dict(vals)} entropy={H:.3f} bit')

print('\n=== 2. calendar 0 的可自证三段（DEVICE-STATE: 12-08 00:00 stale -> 12-09 12:18 部署刷新） ===')
cal = [r for r in E if r['kind'] == 'calendar_day_count']
def seg(r):
    t = local(r['ts'])
    if t >= datetime.datetime(2026,12,9,12,18): return 'C_修复后可自证'
    if t >= datetime.datetime(2026,12,8,0,0):   return 'B_12-08起(stale窗)'
    return 'A_不可自证'
b = collections.defaultdict(list)
for r in cal: b[seg(r)].append(r['ts'])
for k in sorted(b): print(f'{k}: {len(b[k])} 条')
cross = [r['ts'] for r in cal
         if datetime.datetime(2026,12,9,0,0) <= local(r['ts']) < datetime.datetime(2026,12,9,12,18)]
print(f'其中 12-09 00:00~11:20 采到的「明确跨日假 0」: {len(cross)} 条')
for ts in cross: print('   ', ts, '-> 本地', local(ts).strftime('%m-%d %H:%M'))

print('\n=== 3. 原始场景流（采样窗口/设备形态） ===')
print('rows:', len(S), ' device.model:', dict(collections.Counter(r['device']['model'] for r in S)))
print('motion.state:', dict(collections.Counter(r['motion']['state'] for r in S)))
print('display.isOn:', dict(collections.Counter(str(r['display']['isOn']) for r in S)))
print('app.foreground:', dict(collections.Counter(str(r['app']['foreground']) for r in S)))
print('battery.charging:', dict(collections.Counter(str(r['battery']['charging']) for r in S)))
print('network.type:', dict(collections.Counter(r['network']['type'] for r in S)))
print('time.timeZone:', dict(collections.Counter(r['time']['timeZone'] for r in S)))
loc = [(r.get('location') or {}).get('lat') for r in S if r.get('location')]
print('location 无效占位(-999):', sum(1 for x in loc if x == -999), '/', len(loc))

print('\n=== 4. 交叉验证：scene_state 的 ref 与原始快照那一刻 ===')
smap = {r['ts']: r for r in S}
ok = bad = missing = 0
for r in E:
    if r['kind'] != 'scene_state': continue
    src = smap.get(r['ref'].split('scene:', 1)[1])
    if src is None: missing += 1; continue
    want = f"{src['motion']['state']}/{'on' if src['display']['isOn'] else 'off'}"
    if r['value'] == want: ok += 1
    else: bad += 1
print(f'一致 {ok} / 不一致 {bad} / 原始流里找不到 {missing}')

print('\n=== 5. 场景流采样间隔（同秒双写） ===')
ts = sorted(datetime.datetime.fromisoformat(r['ts'].replace('Z','+00:00')).replace(tzinfo=None) for r in S)
gaps = collections.Counter(int((b-a).total_seconds() // 60) for a, b in zip(ts, ts[1:]))
print('间隔(分钟)→次数:', dict(sorted(gaps.items())[:8]))
n_sec = sum(1 for a, b in zip(ts, ts[1:]) if (b-a).total_seconds() < 60)
print(f'间隔<60s: {n_sec} 次；总跨度 {(ts[-1]-ts[0]).total_seconds()/3600:.1f}h；5min 应有 {int((ts[-1]-ts[0]).total_seconds()/300)+1} / 实有 {len(ts)}')
