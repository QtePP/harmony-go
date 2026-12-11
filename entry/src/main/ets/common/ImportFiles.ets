/**
 * ImportFiles —— 「跨应用读进来的文件」共用的纯函数（2026-12-11）
 *
 * 起因：`sys_file_pick` / `sys_photo_pick` / `sys_userfile_read` 会把用户选中的
 * 文件复制到 `<filesDir>/imports/<批次>/`，再由 Node 侧的 dsh `read` / `read_image`
 * 读取。三处都要「安全文件名 / 扩展名 / 文本判定 / 大小措辞 / 目录内直子项解析」，
 * 放在这里（纯函数、不碰设备）才能被 host-side 单测逐条覆盖。
 *
 * 边界：
 *   - 只处理「一个目录下的直接子项」：`resolveEntryPath` 拒绝路径分隔符与 `..`，
 *     不做递归——公共目录里可以有很多层，但工具面只开放一层，读不到别的用户数据。
 *   - 文本判定按扩展名白名单，不嗅探内容：模型要的是「这是不是文本」，不是「像不像文本」。
 *   - 截断只影响预览（模型可再用 read 读全量），不丢文件本身。
 */

/** 一批导入文件里的一条（与 HostBridge 的 bridge 结果同形）。 */
export interface ImportedFile {
  /** 写进 imports 目录后的文件名（已清洗）。 */
  name: string
  /** 沙箱内绝对路径，供 dsh read/read_image 打开。 */
  path: string
  /** 字节数。 */
  size: number
  /** 小写扩展名，不含点；没有则为空串。 */
  ext: string
}

/** 允许内联预览的文本扩展名（小写、不含点）。 */
const TEXT_EXTS: string[] = [
  'txt', 'md', 'markdown', 'json', 'jsonl', 'ndjson', 'csv', 'tsv',
  'log', 'yml', 'yaml', 'xml', 'html', 'htm', 'css', 'js', 'mjs', 'cjs', 'ts',
  'ets', 'sh', 'bash', 'py', 'sql', 'ini', 'conf', 'toml', 'properties'
]

/** 文件名里不允许出现的控制字符（0x00–0x1f、0x7f）。 */
function hasControlChars(value: string): boolean {
  for (let index = 0; index < value.length; index += 1) {
    const code = value.charCodeAt(index)
    if (code < 0x20 || code === 0x7f) {
      return true
    }
  }
  return false
}

export class ImportFiles {
  /**
   * 清洗成「单层目录内的安全文件名」：路径分隔符 / 控制字符 / 首尾空白都处理掉，
   * 挡住 `..`、空名、超长名。放不了安全名字时返回空串，由调用方决定跳过。
   */
  static safeName(raw: string): string {
    const name = raw.trim()
    if (name.length === 0 || name === '.' || name === '..') {
      return ''
    }
    let cleaned = ''
    for (let index = 0; index < name.length; index += 1) {
      const ch = name.charAt(index)
      const code = name.charCodeAt(index)
      const isSeparator = ch === '/' || ch === '\\' || ch === ':' || ch === '*' ||
        ch === '?' || ch === '"' || ch === '<' || ch === '>' || ch === '|'
      cleaned += (isSeparator || code < 0x20 || code === 0x7f) ? '_' : ch
    }
    cleaned = cleaned.trim()
    if (cleaned.length === 0 || cleaned === '.' || cleaned === '..') {
      return ''
    }
    // 前导点会在「导入目录」里被当隐藏文件；加前缀保留可读性。
    if (cleaned.startsWith('.')) {
      cleaned = `file${cleaned}`
    }
    if (cleaned.length > 120) {
      cleaned = cleaned.substring(0, 120)
    }
    return cleaned
  }

  /** 小写扩展名（不含点）；非 ASCII 或超长扩展名返回空串。 */
  static extensionOf(name: string): string {
    const dot = name.lastIndexOf('.')
    if (dot <= 0 || dot === name.length - 1) {
      return ''
    }
    const raw = name.substring(dot + 1).toLowerCase()
    if (raw.length === 0 || raw.length > 12) {
      return ''
    }
    for (let index = 0; index < raw.length; index += 1) {
      const code = raw.charCodeAt(index)
      const isLower = code >= 97 && code <= 122
      const isDigit = code >= 48 && code <= 57
      if (!isLower && !isDigit) {
        return ''
      }
    }
    return raw
  }

  /** 没有扩展名时补一个（图库 URI 有时不带后缀）。 */
  static withFallbackExt(name: string, fallbackExt: string): string {
    if (ImportFiles.extensionOf(name).length > 0) {
      return name
    }
    const ext = fallbackExt.length > 0 ? fallbackExt : 'bin'
    return `${name}.${ext}`
  }

  /**
   * 解析 `suffixes` 参数（逗号分隔，如 ".txt,.md,.json"）成选择器的过滤串。
   * 只接受「点 + 字母/数字」，其余忽略；整体非法返回空串（= 不过滤）。
   */
  static normalizeSuffixFilter(raw: string): string {
    const trimmed = raw.trim()
    if (trimmed.length === 0 || trimmed.length > 200) {
      return ''
    }
    const parts = trimmed.split(',')
    if (parts.length > 20) {
      return ''
    }
    const out: string[] = []
    for (const part of parts) {
      const item = part.trim().toLowerCase()
      if (item.length < 2 || item.length > 10 || !item.startsWith('.')) {
        continue
      }
      let valid = true
      for (let index = 1; index < item.length; index += 1) {
        const code = item.charCodeAt(index)
        const isLower = code >= 97 && code <= 122
        const isDigit = code >= 48 && code <= 57
        if (!isLower && !isDigit) {
          valid = false
          break
        }
      }
      if (valid) {
        out.push(item)
      }
    }
    return out.join(',')
  }

  /** 扩展名是否在白名单里（用于决定能不能内联预览）。 */
  static isTextExt(ext: string): boolean {
    return TEXT_EXTS.indexOf(ext) >= 0
  }

  /** 人类可读大小：B / KB / MB，保留 1 位小数（模型描述用）。 */
  static formatBytes(bytes: number): string {
    if (!Number.isFinite(bytes) || bytes < 0) {
      return '0 B'
    }
    if (bytes < 1024) {
      return `${bytes} B`
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`
    }
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
  }

  /** 把 limit 夹到 [1, max]；非数字/非有限值用默认值。 */
  static clampLimit(value: number, fallback: number, max: number): number {
    if (!Number.isFinite(value) || value < 1) {
      return fallback
    }
    const rounded = Math.floor(value)
    return rounded > max ? max : rounded
  }

  /**
   * 目录 + 名字 → 沙箱路径；只允许「单层直子项」。
   * 名字非法（空、带分隔符、`..`、控制字符）返回空串，调用方报 E_BAD_PARAMS。
   */
  static resolveEntryPath(root: string, name: string): string {
    if (root.length === 0) {
      return ''
    }
    const trimmed = name.trim()
    if (trimmed.length === 0 || trimmed.length > 128) {
      return ''
    }
    if (trimmed === '.' || trimmed === '..') {
      return ''
    }
    if (trimmed.indexOf('/') >= 0 || trimmed.indexOf('\\') >= 0) {
      return ''
    }
    if (hasControlChars(trimmed)) {
      return ''
    }
    return `${root}/${trimmed}`
  }

  /** 预览截断：超过 maxChars 时留前 maxChars 并加显式标记（不假装完整）。 */
  static previewOf(text: string, maxChars: number): string {
    if (text.length === 0) {
      return ''
    }
    const limit = maxChars > 0 ? maxChars : 0
    if (text.length <= limit) {
      return text
    }
    return `${text.substring(0, limit)}\n…（预览截断：全文 ${text.length} 字符，可用 read 读完整文件）`
  }
}
