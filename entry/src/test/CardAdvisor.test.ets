import { describe, it, expect } from '@ohos/hypium'
import { advise, ADVICE_MAX, ADVICE_MAX as MAX, AdviceInput, buildAdvicePrompt, cleanModelAdvice, chooseAdvice } from '../main/ets/common/CardAdvisor'

/**
 * CardAdvisor 的判据表（host-side，无设备）。
 *
 * 2026-12-04 陈景翀：「展现用户当前实时状态下的建议」——建议必须**随状态变**，
 * 所以这里逐条钉死「什么状态 → 哪一句」，并证明同一份记忆数在不同时段给出不同建议。
 */
function mk(
  hour: number,
  motion: string,
  battery: number,
  charging: boolean,
  calendar: number,
  clipboard: boolean,
  memory: number,
  status: string = 'idle',
): AdviceInput {
  return {
    hour: hour,
    minute: 30,
    dayOfWeek: 4,
    motion: motion,
    batteryLevel: battery,
    charging: charging,
    online: true,
    networkType: 'wifi',
    calendarCount: calendar,
    clipboardPresent: clipboard,
    memoryCount: memory,
    status: status,
  }
}

export default function cardAdvisorTest() {
  describe('CardAdvisor', () => {
    it('等确认 > 一切：status=approval 只说确认', 0, () => {
      expect(advise(mk(3, 'still', 5, false, 4, true, 9, 'approval'))).assertEqual('有件事等你确认')
    })

    it('在跑时给看结果入口', 0, () => {
      expect(advise(mk(10, 'still', 50, false, 0, false, 0, 'running'))).assertEqual('上一轮还在跑，点我看结果')
    })

    it('快没电优先于深夜', 0, () => {
      expect(advise(mk(23, 'still', 8, false, 0, false, 2))).assertEqual('电量 8%，先充上？')
    })

    it('充电中不说电量', 0, () => {
      expect(advise(mk(23, 'still', 8, true, 0, false, 2))).assertEqual('夜深了，要定明早的闹钟吗？')
    })

    it('深夜给明天的动作', 0, () => {
      expect(advise(mk(2, 'still', 80, false, 0, false, 2))).assertEqual('夜深了，要定明早的闹钟吗？')
    })

    it('早间有日程先看安排', 0, () => {
      expect(advise(mk(7, 'still', 80, false, 3, false, 2))).assertEqual('早，今天 3 个日程，先看安排？')
    })

    it('在路上给移动场景的动作', 0, () => {
      expect(advise(mk(10, 'walking', 80, false, 0, false, 2))).assertEqual('在路上，要不要听个总结？')
    })

    it('白天有日程看安排', 0, () => {
      expect(advise(mk(14, 'still', 80, false, 2, false, 2))).assertEqual('今天还有 2 个日程，先看安排？')
    })

    it('剪贴板有内容就看看', 0, () => {
      expect(advise(mk(14, 'still', 80, false, 0, true, 2))).assertEqual('剪贴板有东西，要我看看吗？')
    })

    it('什么都没发生时问记忆', 0, () => {
      expect(advise(mk(14, 'still', 80, false, 0, false, 2))).assertEqual('你记得我什么？')
    })

    it('新用户兜底', 0, () => {
      expect(advise(mk(14, 'still', 80, false, 0, false, 0))).assertEqual('你能做什么？')
    })

    it('同一份记忆、不同时段给出不同建议（状态真的参与生成）', 0, () => {
      const night = advise(mk(3, 'still', 80, false, 0, false, 2))
      const day = advise(mk(14, 'still', 80, false, 0, false, 2))
      expect(night).assertEqual('夜深了，要定明早的闹钟吗？')
      expect(day).assertEqual('你记得我什么？')
      expect(night === day).assertFalse()
    })

    it('模型 prompt：只带派生量，不带本体事实原文', 0, () => {
      const prompt = buildAdvicePrompt(mk(6, 'still', 100, true, 0, false, 2))
      expect(prompt.indexOf('06:30') >= 0).assertTrue()
      expect(prompt.indexOf('静止') >= 0).assertTrue()
      expect(prompt.indexOf('电量 100%（充电中）') >= 0).assertTrue()
      expect(prompt.indexOf('今天没有日程') >= 0).assertTrue()
      expect(prompt.indexOf('剪贴板空') >= 0).assertTrue()
      expect(prompt.indexOf('鸿记住 2 件事') >= 0).assertTrue()
      expect(prompt.indexOf('过敏') < 0).assertTrue()
      expect(prompt.indexOf('花生') < 0).assertTrue()
    })

    it('模型输出清洗：去引号、只留第一句、限长', 0, () => {
      expect(cleanModelAdvice('「先充上电吧。」后面还有一句')).assertEqual('先充上电吧')
      expect(cleanModelAdvice('建议：先把闹钟定了。')).assertEqual('建议：先把闹钟定了')
      const long = cleanModelAdvice('这是一句特别特别长的建议'.repeat(5))
      expect(long.length <= MAX).assertTrue()
    })

    it('仲裁：running/approval 永远用规则句', 0, () => {
      const model = chooseAdvice('规则句', 'model', '模型句', Date.now() - 1000, Date.now(), 'running')
      expect(model.kind).assertEqual('rule')
      expect(model.text).assertEqual('规则句')
      const appr = chooseAdvice('规则句', 'model', '模型句', Date.now() - 1000, Date.now(), 'approval')
      expect(appr.kind).assertEqual('rule')
    })

    it('仲裁：未过期的模型建议优先于规则句', 0, () => {
      const now = Date.now()
      const fresh = chooseAdvice('规则句', 'model', '模型句', now - 60 * 1000, now, 'idle')
      expect(fresh.kind).assertEqual('model')
      expect(fresh.text).assertEqual('模型句')
    })

    it('仲裁：模型建议过期后回到规则句', 0, () => {
      const now = Date.now()
      const stale = chooseAdvice('规则句', 'model', '模型句', now - 2 * 60 * 60 * 1000, now, 'idle')
      expect(stale.kind).assertEqual('rule')
      expect(stale.text).assertEqual('规则句')
    })

    it('所有建议都不超卡片一行的预算', 0, () => {
      const inputs = [
        mk(3, 'still', 80, false, 0, false, 2),
        mk(7, 'walking', 80, false, 3, false, 2),
        mk(14, 'driving', 5, false, 4, true, 9, 'approval'),
        mk(14, 'unknown', 80, false, 0, true, 2),
      ]
      for (const input of inputs) {
        expect(advise(input).length <= ADVICE_MAX).assertTrue()
      }
    })
  })
}
