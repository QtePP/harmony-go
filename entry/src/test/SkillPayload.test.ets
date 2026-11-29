import { describe, it, expect } from '@ohos/hypium'
import { detectSkillPayload } from '../main/ets/model/SkillPayload'

/**
 * Share-to-install is additive, so the detector is the gate that decides
 * whether the app is allowed to write anything to disk at all. Every ordinary
 * share must return null and fall through to the plain composer prefill that
 * ShareInbox has always had.
 *
 * The documents exercised here are the ones a user can plausibly share: a real
 * SKILL.md (with and without extra keys, CRLF, quoted values), a SKILL.md
 * missing a required key, something that is not frontmatter at all, and a name
 * that would produce an unsafe directory name.
 */

/** A complete document, i.e. exactly what scripts/hong-skill-check.mjs accepts. */
const VALID: string = `---
name: weekly-report
description: 把这一周的工作整理成周报，用户说「写周报」时使用。
whenToUse: 用户说「写周报」「总结这周」。
---

# 周报

按顺序做三件事：先读这周的日程，再读这周的对话，最后合成三行。`

export default function skillPayloadTest() {
  describe('SkillPayload / detect', () => {
    it('installs a complete SKILL.md and keeps the body verbatim', 0, () => {
      const payload = detectSkillPayload(VALID)
      expect(payload !== null).assertTrue()
      if (payload !== null) {
        expect(payload.name).assertEqual('weekly-report')
        // The body is what lands in SKILL.md: frontmatter included, no rewrap.
        expect(payload.body).assertEqual(VALID)
      }
    })

    it('accepts CRLF, extra frontmatter keys and quoted values', 0, () => {
      const crlf = `---\r\nname: "device-check"\r\ndescription: 检查设备状态\r\nowner: me\r\n---\r\n\r\n正文`
      const payload = detectSkillPayload(crlf)
      expect(payload !== null).assertTrue()
      if (payload !== null) {
        expect(payload.name).assertEqual('device-check')
        expect(payload.body).assertEqual(crlf)
      }
    })

    it('rejects frontmatter without name', 0, () => {
      const text = `---
description: 只写了描述，没有名字
---

# 正文`
      expect(detectSkillPayload(text)).assertNull()
    })

    it('rejects frontmatter without description', 0, () => {
      const text = `---
name: no-description
---

# 正文`
      expect(detectSkillPayload(text)).assertNull()
    })

    it('rejects an empty description value', 0, () => {
      const text = `---
name: empty-description
description:
---

# 正文`
      expect(detectSkillPayload(text)).assertNull()
    })

    it('rejects plain shared text that is not frontmatter', 0, () => {
      // The ordinary share path. This is the case that must stay untouched.
      expect(detectSkillPayload('今天下午三点开会，记得带电脑。')).assertNull()
      expect(detectSkillPayload('# 一篇普通的 Markdown\n\n没有 frontmatter')).assertNull()
      // Mentions the keys but never opens a frontmatter block.
      expect(detectSkillPayload('config:\nname: x\ndescription: y\n')).assertNull()
    })

    it('rejects a name that is not a dsh skill name', 0, () => {
      for (const bad of ['Weekly-Report', 'weekly_report', 'weekly report', '../escape',
        '-leading', 'trailing-', 'double--hyphen']) {
        const text = `---
name: ${bad}
description: 名字不合规
---

# 正文`
        expect(detectSkillPayload(text)).assertNull()
      }
    })

    it('rejects unterminated frontmatter', 0, () => {
      const text = `---
name: unterminated
description: 没有结束的 ---

# 正文`
      expect(detectSkillPayload(text)).assertNull()
    })

    it('rejects a rule-like opener that is not exactly three dashes', 0, () => {
      const text = `----
name: four-dashes
description: 开头不是标准 frontmatter
---
`
      expect(detectSkillPayload(text)).assertNull()
    })
  })
}
