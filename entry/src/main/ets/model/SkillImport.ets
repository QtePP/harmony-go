import { fileIo as fs } from '@kit.CoreFileKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { detectSkillPayload } from './SkillPayload'

/**
 * Writes a user-shared SKILL.md into the one directory dsh watches.
 *
 * `<filesDir>/dsh-home/skills` is not an arbitrary choice — `NodeHost` starts
 * dsh with `dshHome = <filesDir>/dsh-home`, and `@deepseek-ai/dsh-skill-filesystem`
 * scans `<dshHome>/skills` with `watch=true`, so a directory written here becomes
 * a usable skill on the next turn: no restart, no payload change, no NodeHost edit.
 * The three built-in skills already live in the same tree, and `ensureSkills`
 * only ever rewrites *its own* names, so a user skill is never touched by an
 * app upgrade.
 *
 * Idempotency rule (deliberate, and the reason it is not a plain overwrite):
 *   · same body       → no write at all (`UNCHANGED`);
 *   · different body  → the installed SKILL.md stays authoritative and the
 *                       incoming text lands next to it as `SKILL.md.bak`
 *                       (`KEPT`), so a re-share can never silently swap a
 *                       working skill for a broken one — the user can diff and
 *                       delete the .bak once they are sure.
 * Every failure is swallowed: installing a skill must never break the plain
 * "share text into the composer" path that ShareInbox has always had.
 */

/** What happened to one shared payload. `NONE` = ordinary text, untouched. */
export enum SkillImportStatus {
  NONE = 'none',
  INSTALLED = 'installed',
  UNCHANGED = 'unchanged',
  KEPT = 'kept',
  FAILED = 'failed'
}

/** The result of one import attempt, for the caller's log line. */
export interface SkillImportOutcome {
  status: SkillImportStatus
  name: string
  /** Absolute path of the skill file when one exists after the call. */
  path: string
  /** One short sentence for hilog; empty when nothing was found. */
  detail: string
}

const SKILL_FILE: string = 'SKILL.md'
/** Incoming body kept when a same-named skill is already installed. */
const BACKUP_FILE: string = 'SKILL.md.bak'
/** Append-only trace of imports (survives for `hdc shell` / bug reports). */
const IMPORT_LOG: string = '.import.log'
const HOME_DIR: string = 'dsh-home'
const SKILLS_DIR: string = 'skills'

/**
 * Import `text` as a skill if — and only if — it is one.
 *
 * Returns `NONE` for every ordinary shared text, which is the signal to the
 * caller that the old prefill behavior is the whole behavior.
 */
export function importSharedSkill(filesDir: string, text: string): SkillImportOutcome {
  const payload = detectSkillPayload(text)
  if (payload === null) {
    return { status: SkillImportStatus.NONE, name: '', path: '', detail: '' }
  }
  const skillsRoot = `${filesDir}/${HOME_DIR}/${SKILLS_DIR}`
  const dir = `${skillsRoot}/${payload.name}`
  const file = `${dir}/${SKILL_FILE}`
  try {
    // `dsh-home` may not exist yet: a cold-start share can arrive before
    // NodeHost has booted and created the tree.
    if (!ensureDir(`${filesDir}/${HOME_DIR}`) || !ensureDir(skillsRoot) || !ensureDir(dir)) {
      return { status: SkillImportStatus.FAILED, name: payload.name, path: '',
        detail: '创建技能目录失败' }
    }
    if (fs.accessSync(file)) {
      const current = readText(file)
      if (current !== null && current === payload.body) {
        appendLog(skillsRoot, payload.name, 'unchanged')
        return { status: SkillImportStatus.UNCHANGED, name: payload.name, path: file,
          detail: '同名技能内容相同，未改动' }
      }
      const backup = `${dir}/${BACKUP_FILE}`
      writeText(backup, payload.body)
      appendLog(skillsRoot, payload.name, 'kept')
      return { status: SkillImportStatus.KEPT, name: payload.name, path: file,
        detail: `同名技能已存在，新内容存到 ${BACKUP_FILE}` }
    }
    writeText(file, payload.body)
    appendLog(skillsRoot, payload.name, 'installed')
    return { status: SkillImportStatus.INSTALLED, name: payload.name, path: file,
      detail: '' }
  } catch (error) {
    hilog.warn(0x0000, 'SkillImport', 'import %{public}s failed: %{public}s',
      payload.name, `${error}`)
    return { status: SkillImportStatus.FAILED, name: payload.name, path: '', detail: `${error}` }
  }
}

/** Create one directory level if missing; true when it is there afterwards. */
function ensureDir(path: string): boolean {
  if (fs.accessSync(path)) {
    return true
  }
  try {
    fs.mkdirSync(path, true)
  } catch (error) {
    // Raced with another writer (NodeHost booting) or the parent is gone:
    // the accessSync below is the real answer.
  }
  return fs.accessSync(path)
}

/** Read a text file; null when it cannot be read (treated as "different"). */
function readText(path: string): string | null {
  try {
    return fs.readTextSync(path)
  } catch (error) {
    return null
  }
}

/** Create or replace one text file. */
function writeText(path: string, content: string): void {
  const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
  try {
    fs.writeSync(file.fd, content)
  } finally {
    fs.closeSync(file)
  }
}

/**
 * Append one line to `<skills>/.import.log` (`<ISO time> <name> <status>`).
 * The log is best-effort: an unwritable log must not fail the import.
 */
function appendLog(skillsRoot: string, name: string, status: string): void {
  try {
    const path = `${skillsRoot}/${IMPORT_LOG}`
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY |
      fs.OpenMode.APPEND)
    try {
      fs.writeSync(file.fd, `${new Date().toISOString()} ${name} ${status}\n`)
    } finally {
      fs.closeSync(file)
    }
  } catch (error) {
    // evidence trail only — never a reason to fail the import
  }
}
