import { describe, it, expect } from '@ohos/hypium'
import {
  shouldRefreshDeviceState,
  DEVICE_STATE_MAX_AGE_MINUTES,
} from '../main/ets/common/DeviceStateRefresh'

/**
 * `DEVICE-STATE.md` 刷新判据的 host-side 单测（无设备）。
 *
 * 由来（2026-12-09 06:5x 真机）：App 连续跑 30.8 小时，`DEVICE-STATE.md` 停在 12-08 00:00，
 * 12-09 的采样仍把「12-08 启动时的今日日程」记成 12-09 的 0。
 * 这里钉死四类边界：跨日 / 同日内阈值 / 坏 stamp / 未来 stamp。
 */
export default function deviceStateRefreshTest() {
  describe('DeviceStateRefresh', () => {
    it('真机夹具：12-08 写的快照，12-09 06:50 必须刷（stale_day）', 0, () => {
      const d = shouldRefreshDeviceState('2026-12-08 00:00', new Date(2026, 11, 9, 6, 50))
      expect(d.refresh).assertTrue()
      expect(d.reason).assertEqual('stale_day')
    })

    it('同一天 20 分钟内不刷（省日历读）', 0, () => {
      const d = shouldRefreshDeviceState('2026-12-09 06:00', new Date(2026, 11, 9, 6, 20))
      expect(d.refresh).assertFalse()
      expect(d.reason).assertEqual('fresh')
    })

    it('同一天超过阈值要刷（stale_age）', 0, () => {
      const d = shouldRefreshDeviceState('2026-12-09 06:00', new Date(2026, 11, 9, 6, 31))
      expect(d.refresh).assertTrue()
      expect(d.reason).assertEqual('stale_age')
    })

    it('跨午夜必刷——哪怕只隔 20 分钟（昨日日程不能当今天）', 0, () => {
      const d = shouldRefreshDeviceState('2026-12-08 23:40', new Date(2026, 11, 9, 0, 0))
      expect(d.refresh).assertTrue()
      expect(d.reason).assertEqual('stale_day')
    })

    it('空 / 格式坏 → 刷（no_stamp；fail-open 到重写，不沿用坏快照）', 0, () => {
      expect(shouldRefreshDeviceState('', new Date(2026, 11, 9, 6, 50)).reason).assertEqual('no_stamp')
      const d = shouldRefreshDeviceState('（空）', new Date(2026, 11, 9, 6, 50))
      expect(d.refresh).assertTrue()
      expect(d.reason).assertEqual('no_stamp')
    })

    it('未来时间戳 → 刷（future_stamp；时钟回拨/坏 stamp 不当作新鲜）', 0, () => {
      const d = shouldRefreshDeviceState('2026-12-09 08:00', new Date(2026, 11, 9, 6, 50))
      expect(d.refresh).assertTrue()
      expect(d.reason).assertEqual('future_stamp')
    })

    it('阈值常量 = 30 分钟（刷新节奏按它判）', 0, () => {
      expect(DEVICE_STATE_MAX_AGE_MINUTES).assertEqual(30)
    })
  })
}
