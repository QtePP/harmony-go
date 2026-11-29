/**
 * Recognises a SKILL.md document inside text the user shared into the app.
 *
 * Why this is a separate, import-free module: sharing a real SKILL.md must both
 * install the skill AND keep the old behavior of prefilling the composer with
 * the shared text, while sharing any other text must behave exactly as before.
 * The decision "is this a skill?" therefore has to be a pure function that a
 * LocalUnit test can pin without a device, an ability context or a file system.
 *
 * Format taken from `scripts/hong-skill-check.mjs` (the same rules dsh's
 * `skill-filesystem` enforces, and the ones that silently drop a whole skill
 * when they are wrong):
 *
 *   ---
 *   name: device-check
 *   description: …
 *   ---
 *
 *   # body — stored verbatim, never parsed here.
 */

/** One shared SKILL.md: the validated name plus the text to write to disk. */
export interface SkillPayload {
  /** Frontmatter `name`, already checked against dsh's naming rule. */
  name: string
  /** The shared text itself — byte-for-byte what lands in SKILL.md. */
  body: string
}

/**
 * dsh indexes a skill by its directory name, so the frontmatter `name` has to
 * be a safe path segment: lowercase alnum segments joined by single hyphens.
 * Uppercase, underscores, dots, slashes and leading/trailing/double hyphens are
 * all refused here instead of becoming a surprising directory name later.
 */
const SKILL_NAME: RegExp = /^[a-z0-9]+(-[a-z0-9]+)*$/

/** A top-level YAML key we are willing to read (`name`, `description`, …). */
const FIELD_KEY: RegExp = /^[A-Za-z][A-Za-z0-9_-]*$/

/** The two keys the dispatch requires: a skill without either is not a skill. */
const REQUIRED_FIELDS: string[] = ['name', 'description']

/**
 * Detect a shared SKILL.md; `null` means "this is ordinary shared text".
 *
 * Deliberately strict: the text has to start with `---`, have a closing `---`
 * line, and carry a non-empty `name` and `description`. A chat message that
 * merely *mentions* `name:` (a snippet, a diff, a log) therefore falls through
 * to the plain prefill path instead of quietly installing a skill.
 */
export function detectSkillPayload(text: string): SkillPayload | null {
  if (text.length === 0) {
    return null
  }
  // Parse a normalized copy: a share from another app may carry a BOM and
  // CRLF line endings. `body` below keeps the original text untouched.
  const source = normalize(text)
  if (!source.startsWith('---')) {
    return null
  }
  const lines = source.split('\n')
  if (lines[0].trim() !== '---') {
    // Rejects `----`, `--- 20:31`, and anything else that only starts with dashes.
    return null
  }
  let close = -1
  for (let index = 1; index < lines.length; index++) {
    if (lines[index].trim() === '---') {
      close = index
      break
    }
  }
  if (close < 0) {
    // Unterminated frontmatter: not a complete document, so not installable.
    return null
  }
  const fields = readFrontmatter(lines, 1, close)
  for (const key of REQUIRED_FIELDS) {
    const value = fields.get(key)
    if (value === undefined || value.length === 0) {
      return null
    }
  }
  const name = fields.get('name')
  if (name === undefined || !SKILL_NAME.test(name)) {
    return null
  }
  const payload: SkillPayload = { name: name, body: text }
  return payload
}

/** Strip a BOM and fold CRLF/CR to LF so line parsing is uniform. */
function normalize(text: string): string {
  let source = text
  if (source.charCodeAt(0) === 0xFEFF) {
    source = source.substring(1)
  }
  return source.replace(/\r\n/g, '\n').replace(/\r/g, '\n')
}

/**
 * Read the top-level `key: value` pairs of the frontmatter between two `---`
 * lines. Nested YAML (indented lines) is skipped rather than guessed at: only
 * top-level keys decide whether this is a skill.
 */
function readFrontmatter(lines: string[], from: number, to: number): Map<string, string> {
  const fields: Map<string, string> = new Map<string, string>()
  for (let index = from; index < to; index++) {
    const line = lines[index]
    if (line.trim().length === 0) {
      continue
    }
    if (line.startsWith(' ') || line.startsWith('\t') || line.startsWith('#')) {
      continue
    }
    const at = line.indexOf(':')
    if (at <= 0) {
      continue
    }
    const key = line.substring(0, at).trim()
    if (!FIELD_KEY.test(key)) {
      continue
    }
    fields.set(key, unquote(line.substring(at + 1).trim()))
  }
  return fields
}

/** `name: "x"` and `name: 'x'` mean the same thing as `name: x`. */
function unquote(value: string): string {
  if (value.length >= 2) {
    const first = value.charAt(0)
    const last = value.charAt(value.length - 1)
    if ((first === '"' && last === '"') || (first === "'" && last === "'")) {
      return value.substring(1, value.length - 1).trim()
    }
  }
  return value
}
