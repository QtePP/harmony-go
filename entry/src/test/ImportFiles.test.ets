import { describe, it, expect } from '@ohos/hypium'
import { ImportFiles } from '../main/ets/common/ImportFiles'

/**
 * ImportFiles 的判据表（host-side，无设备）。
 *
 * 2026-12-11「跨系统跨应用读取信息」P0：选择器/公共目录读进来的文件要落进
 * `<filesDir>/imports/`，由 dsh 的 read/read_image 读。这里钉死三件不依赖设备的事：
 *   ① 文件名清洗挡住路径注入（`..`/`/`/控制字符）；
 *   ② 「单层直子项」解析只放一层，读不到别的目录；
 *   ③ 大小/扩展名/预览措辞不撒谎（截断必须显式标注）。
 */
export default function importFilesTest() {
  describe('ImportFiles / safeName', () => {
    it('普通文件名原样保留', 0, () => {
      expect(ImportFiles.safeName('report.txt')).assertEqual('report.txt')
      expect(ImportFiles.safeName('  会议记录.md  ')).assertEqual('会议记录.md')
    })

    it('路径分隔符替换成下划线（不许构造子路径）', 0, () => {
      expect(ImportFiles.safeName('a/b.txt')).assertEqual('a_b.txt')
      expect(ImportFiles.safeName('a\\b.txt')).assertEqual('a_b.txt')
    })

    it('空名 / . / .. 返回空串（调用方跳过）', 0, () => {
      expect(ImportFiles.safeName('')).assertEqual('')
      expect(ImportFiles.safeName('   ')).assertEqual('')
      expect(ImportFiles.safeName('.')).assertEqual('')
      expect(ImportFiles.safeName('..')).assertEqual('')
    })

    it('控制字符替换成下划线', 0, () => {
      expect(ImportFiles.safeName('a\u0001b.txt')).assertEqual('a_b.txt')
    })

    it('超长名截到 120 字符', 0, () => {
      const long = 'x'.repeat(300)
      expect(ImportFiles.safeName(long).length).assertEqual(120)
    })
  })

  describe('ImportFiles / extension + size', () => {
    it('extensionOf 小写、拒绝非 ASCII', 0, () => {
      expect(ImportFiles.extensionOf('A.TXT')).assertEqual('txt')
      expect(ImportFiles.extensionOf('noext')).assertEqual('')
      expect(ImportFiles.extensionOf('.env')).assertEqual('')
      expect(ImportFiles.extensionOf('a.文本')).assertEqual('')
    })

    it('withFallbackExt 只在没有扩展名时补', 0, () => {
      expect(ImportFiles.withFallbackExt('a.jpg', 'jpg')).assertEqual('a.jpg')
      expect(ImportFiles.withFallbackExt('a', 'jpg')).assertEqual('a.jpg')
    })

    it('isTextExt 只认白名单', 0, () => {
      expect(ImportFiles.isTextExt('md')).assertTrue()
      expect(ImportFiles.isTextExt('json')).assertTrue()
      expect(ImportFiles.isTextExt('jpg')).assertFalse()
    })

    it('formatBytes 用 B/KB/MB，不出现负数', 0, () => {
      expect(ImportFiles.formatBytes(0)).assertEqual('0 B')
      expect(ImportFiles.formatBytes(1024)).assertEqual('1.0 KB')
      expect(ImportFiles.formatBytes(1536)).assertEqual('1.5 KB')
      expect(ImportFiles.formatBytes(-5)).assertEqual('0 B')
    })

    it('clampLimit 夹到 [1,max] 并用默认值兜底', 0, () => {
      expect(ImportFiles.clampLimit(0, 20, 50)).assertEqual(20)
      expect(ImportFiles.clampLimit(999, 20, 50)).assertEqual(50)
      expect(ImportFiles.clampLimit(3.9, 20, 50)).assertEqual(3)
      expect(ImportFiles.clampLimit(Number.NaN, 20, 50)).assertEqual(20)
    })
  })

  describe('ImportFiles / 单层直子项', () => {
    it('目录 + 普通名 → 路径', 0, () => {
      expect(ImportFiles.resolveEntryPath('/d', 'a.txt')).assertEqual('/d/a.txt')
    })

    it('带分隔符 / .. / 控制字符 → 拒绝', 0, () => {
      expect(ImportFiles.resolveEntryPath('/d', '../x')).assertEqual('')
      expect(ImportFiles.resolveEntryPath('/d', 'a/b')).assertEqual('')
      expect(ImportFiles.resolveEntryPath('/d', 'a\\b')).assertEqual('')
      expect(ImportFiles.resolveEntryPath('/d', 'a\u0000b')).assertEqual('')
      expect(ImportFiles.resolveEntryPath('/d', '')).assertEqual('')
    })
  })

  describe('ImportFiles / suffix + preview', () => {
    it('normalizeSuffixFilter 只留「点 + 字母数字」', 0, () => {
      expect(ImportFiles.normalizeSuffixFilter('.TXT, .md ,json,..')).assertEqual('.txt,.md')
      expect(ImportFiles.normalizeSuffixFilter('')).assertEqual('')
    })

    it('previewOf 截断必须显式标注（不假装完整）', 0, () => {
      expect(ImportFiles.previewOf('short', 100)).assertEqual('short')
      const capped = ImportFiles.previewOf('0123456789', 4)
      expect(capped.startsWith('0123')).assertTrue()
      expect(capped.includes('预览截断')).assertTrue()
    })
  })
}
