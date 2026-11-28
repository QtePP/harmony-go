#!/usr/bin/env node
/**
 * Assemble the on-device dsh payload.
 *
 * Produces `entry/src/main/resources/rawfile/dsh-payload.zip`, which the ArkTS
 * host extracts into the app sandbox on first launch and then hands to the
 * in-process Node runtime as its working tree.
 *
 * Layout inside the archive:
 *
 *   bootstrap.cjs        Node entry (TCP bridge + stdio hijack + dsh boot)
 *   fetch-shim.cjs       pure-JS fetch for --jitless (no WebAssembly)
 *   package.json         {"type":"commonjs"}
 *   node_modules/        @deepseek-ai/dsh and its dependencies
 *   profile-ohos/        custom `ohos` profile template (pure-JS search bundle);
 *                        bootstrap.cjs copies it into $DSH_HOME/profiles and
 *                        remaps DSH_PROFILE=acp -> ohos when present
 *   patches/             profile patch YAMLs (platform + user capability toggles)
 *   read-fence.mjs       deny list for model-facing reads (credentials, logs,
 *                        sessions); wired into dsh-tool-fs at assembly time
 *
 * Usage:
 *   node scripts/assemble-payload.mjs                # install the pinned version + pack
 *   node scripts/assemble-payload.mjs --skip-install  # repack existing staging
 *   node scripts/assemble-payload.mjs --skip-pack     # stage only (CI runs the plugin tests here)
 *   node scripts/assemble-payload.mjs --dsh-version 0.2.2-rc.6   # explicit override
 *
 * The version is PINNED, not `latest`: this tree is the single source of the
 * AI capability, so a rebuild must never silently swap the brain. Bumping it
 * is a deliberate change that carries the doc updates (AGENTS.md §2/§6/§7,
 * tool table, search provider) and a fresh three-stage validation with it.
 */

import { execFileSync } from 'node:child_process'
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const args = process.argv.slice(2)
const stagingIndex = args.indexOf('--staging')
// A fresh staging directory avoids deleting an existing tree (which may be
// large enough to trip safety guards); reuse one explicitly with --staging.
const STAGING = resolve(ROOT, stagingIndex >= 0 ? args[stagingIndex + 1] : '.build/payload')
const OUT = join(ROOT, 'entry', 'src', 'main', 'resources', 'rawfile', 'dsh-payload.zip')
const HOST_DIR = join(ROOT, 'host')

/** Pinned dsh version shipped in the payload. See the header for the policy. */
const PINNED_DSH_VERSION = '0.2.2-rc.5'

const skipInstall = args.includes('--skip-install')
// CI needs the staged tree (to run the plugin unit tests) but must not spend
// two minutes compressing 1 GB into a 111 MB zip it will not use.
const skipPack = args.includes('--skip-pack')
const versionIndex = args.indexOf('--dsh-version')
const dshVersion = versionIndex >= 0 ? args[versionIndex + 1] : PINNED_DSH_VERSION

function run(command, commandArgs, cwd) {
  process.stdout.write(`$ ${command} ${commandArgs.join(' ')}\n`)
  execFileSync(command, commandArgs, { cwd, stdio: 'inherit' })
}

function prepareStaging() {
  mkdirSync(STAGING, { recursive: true })
  if (skipInstall) {
    process.stdout.write('reusing staging tree (--skip-install)\n')
    return
  }

  rmSync(join(STAGING, 'node_modules'), { recursive: true, force: true })
  writeFileSync(join(STAGING, 'package.json'), JSON.stringify({
    name: 'dsh-ohos-payload',
    private: true,
    type: 'commonjs',
    // isomorphic-git backs @ohos/dsh-tool-git: pure JS, no WASM, pinned because
    // the tool's error handling was measured against this major.
    dependencies: { '@deepseek-ai/dsh': dshVersion, 'isomorphic-git': '1.44.17' }
  }, null, 2))

  // --ignore-scripts is required: koffi (a regular dsh dependency) runs a
  // cmake build on install and fails on machines without a toolchain. Its
  // prebuilt FFI binary is useless on HarmonyOS anyway — the platform only
  // executes code inside the app's own signing domain.
  run('npm', ['install', '--ignore-scripts', '--no-audit', '--no-fund'], STAGING)
}

function stageHost() {
  for (const file of ['bootstrap.cjs', 'fetch-shim.cjs', 'require-builtin-shim.cjs',
                      'sharp-stub.cjs', 'undici-esm.mjs', 'undici-hooks.mjs',
                      'read-fence.mjs', 'read-fence.test.mjs']) {
    cpSync(join(HOST_DIR, file), join(STAGING, file))
  }
  // Profile patches travel with the payload; presence of ohos.patch.yml (not
  // the .example) is what activates them at boot.
  const patches = join(HOST_DIR, 'patches')
  if (existsSync(patches)) {
    cpSync(patches, join(STAGING, 'patches'), { recursive: true })
  }
  writeFileSync(join(STAGING, 'package.json'), JSON.stringify({
    name: 'dsh-ohos-payload',
    private: true,
    type: 'commonjs',
    main: 'bootstrap.cjs'
  }, null, 2))
}

/**
 * Stage the custom `ohos` profile template (pure-JS glob/grep search bundle
 * and friends). bootstrap.cjs looks for `<payload>/profile-ohos/profiles/ohos`
 * at boot: present → install into $DSH_HOME/profiles + remap acp → ohos;
 * absent → stock profiles only.
 */
function stageProfileTemplate() {
  const source = join(HOST_DIR, 'profile-ohos', 'profiles')
  if (!existsSync(join(source, 'ohos', 'package.json'))) {
    throw new Error(`ohos profile template missing: ${join(source, 'ohos', 'package.json')}`)
  }
  rmSync(join(STAGING, 'profile-ohos'), { recursive: true, force: true })
  cpSync(source, join(STAGING, 'profile-ohos', 'profiles'), { recursive: true })
}

/**
 * Replace the POSIX flock binding with a single-process no-op.
 *
 * HarmonyOS forbids fork/exec, so the app process is the only writer of the
 * session JSONL files and a lock can never contend. The native platform
 * package `@deepseek-ai/node-addon-system-<platform>-<arch>` has no
 * openharmony build, and the original flock.js rejects non-linux/darwin
 * platforms outright (ERR_FLOCK_UNSUPPORTED_PLATFORM) — the session
 * persistence layer imports it lazily at first turn and every turn would
 * fail with a module-not-found on the platform package.
 */
/**
 * Ship the repo's markdown docs inside the payload.
 *
 * The device has no checkout, so these are the only copy of the architecture
 * notes that exists there — useful when the on-device agent is asked how the
 * shell works. They are a BUILD-TIME SNAPSHOT: the repo copies stay
 * authoritative, and nothing reads them at boot.
 */
function stageDocs() {
  const docs = join(ROOT, 'docs')
  if (!existsSync(docs)) {
    return
  }
  const target = join(STAGING, 'docs')
  rmSync(target, { recursive: true, force: true })
  mkdirSync(target, { recursive: true })
  let copied = 0
  for (const entry of readdirSync(docs, { withFileTypes: true })) {
    if (!entry.isFile() || !entry.name.endsWith('.md')) {
      continue
    }
    cpSync(join(docs, entry.name), join(target, entry.name))
    copied++
  }
  process.stdout.write(`docs: staged ${copied} markdown files into payload/docs\n`)
}

function patchNodeModules() {
  const flock = join(STAGING, 'node_modules', '@deepseek-ai', 'node-addon-system', 'lib', 'flock.js')
  if (!existsSync(flock)) {
    throw new Error(`flock entry missing after install: ${flock}`)
  }
  writeFileSync(flock, [
    '/** Single-process no-op flock — HarmonyOS payload patch, see scripts/assemble-payload.mjs. */',
    'export async function tryLockExclusive(_fd) {',
    '\treturn',
    '}',
    ''
  ].join('\n'))
}

/**
 * Fence the model-facing `read` / `read_image` tools away from app secrets.
 *
 * dsh's file sandbox covers mutations only: every mode lets a read open any
 * path the process can open, so `<filesDir>/dsh-home/.api-key`,
 * `.git-token`, session logs and the ontology database sit one directory
 * above the workspace with nothing in between. Both read tools resolve
 * through `resolveRegularReadTarget`, so one guard there closes the seam for
 * both.
 *
 * The policy itself lives in `read-fence.mjs` (staged at the payload root,
 * unit-tested in `read-fence.test.mjs`); this function only wires it in. The
 * anchor is exact on purpose: if a dsh upgrade moves that line, assembly
 * fails loudly instead of shipping an open read path.
 */
function patchReadFence() {
  const file = join(STAGING, 'node_modules', '@deepseek-ai', 'dsh-tool-fs', 'lib', 'index.js')
  if (!existsSync(file)) {
    throw new Error(`read fence: dsh-tool-fs entry missing: ${file}`)
  }
  const source = readFileSync(file, 'utf8')
  if (source.includes('read-fence.mjs')) {
    process.stdout.write('read fence: already patched\n')
    return
  }
  const anchor = '\tconst target = await ctx.fs.resolve(requestedPath, await sessionResolveOptions(ctx, exec));\n'
  if (!source.includes(anchor)) {
    throw new Error('read fence: resolveRegularReadTarget anchor not found; dsh-tool-fs layout changed (update scripts/assemble-payload.mjs)')
  }
  const guard = [
    anchor,
    '\t// HarmonyGo: refuse model-facing reads of credentials, logs, sessions and',
    '\t// other apps\' shared data. Policy: <payload>/read-fence.mjs.',
    '\tif (typeof process.env.DSH_PAYLOAD_ROOT === "string" && process.env.DSH_PAYLOAD_ROOT.length > 0) {',
    '\t\tconst fence = await import(`${process.env.DSH_PAYLOAD_ROOT}/read-fence.mjs`);',
    '\t\tfence.assertReadAllowed(target.targetKey, target.displayPath);',
    '\t}',
    ''
  ].join('\n')
  writeFileSync(file, source.replace(anchor, guard))
  process.stdout.write('read fence: patched dsh-tool-fs resolveRegularReadTarget\n')
}

/**
 * Drop packages that can never load on HarmonyOS.
 *
 * dsh 0.2.2 pulls in ~312 MB of LibreOffice kits (darwin-arm64 + wasm) and a
 * darwin sharp/sherpa pair. None of them can run here: the platform executes
 * only inside the app's signing domain (no native prebuilts), and jitless means
 * no WebAssembly. They were 225 MB -> 353 MB of the payload for code that is
 * unreachable, so prune them and let the zip stay near its old size.
 *
 * Deliberately conservative, and learned the hard way: `dsh-subprocess-local`
 * imports `@deepseek-ai/dsh-win32-process` statically even on other platforms,
 * so pruning it by name broke the boot ("2 required plugins did not activate").
 * Only packages that are loaded lazily or never may be removed; the boot smoke
 * is what proves it, so run it after any change to this list.
 */
function pruneForeignPlatformPackages() {
  const modules = join(STAGING, 'node_modules')
  const doomed = [
    '@deepseek-ai/libreoffice-kit-darwin-arm64',
    '@deepseek-ai/libreoffice-kit-wasm',
    '@deepseek-ai/node-addon-system-darwin-arm64',
    'sherpa-onnx-darwin-arm64',
    'sherpa-onnx-win-x64',
    'sherpa-onnx-linux-x64',
    // 2026-11-28 第二批：OHOS 是 aarch64-linux，下面这些是 macOS/Windows 的
    // 原生二进制或 prebuild，require 时必然走 platform 不匹配分支。留在包里
    // 只占体积，不提供任何设备上可执行的能力。
    // `@img/sharp-wasm32` 故意保留：darwin 原生被删之后，wasm 是 sharp 在设备上
    // 唯一可能跑通的路径（图像处理），删了会让图片链路直接不可用。
    '@img/sharp-libvips-darwin-arm64',
    '@img/sharp-darwin-arm64',
    '@vscode/ripgrep-darwin-arm64',
    '@koromix/koffi-darwin-arm64',
    'node-addon-require-builtin-darwin-arm64'
    // NOT '@deepseek-ai/dsh-win32-process': dsh-subprocess-local imports it
    // statically even on non-Windows, so pruning it fails plugin activation
    // (2026-11-28 19:0x regression: device log showed
    //  Cannot find package '@deepseek-ai/dsh-win32-process'
    //  imported from .../dsh-subprocess-local/lib/index.js).
    // It is also tiny; keeping it costs nothing on device.
  ]
  let freed = 0
  for (const name of doomed) {
    const target = join(modules, name)
    if (!existsSync(target)) {
      continue
    }
    freed += dirSize(target)
    rmSync(target, { recursive: true, force: true })
  }
  if (freed > 0) {
    process.stdout.write(`pruned ${Math.round(freed / 1048576)} MB of foreign-platform packages\n`)
  }
}

/**
 * Strip the half of the payload the device can never read.
 *
 * A published dsh package ships three trees: `lib/` (what Node executes),
 * `src/` (TypeScript sources) and `*.d.ts` + `*.map` (editor and debugger
 * artifacts). Only the first is loadable here — Node never parses `.ts`, and
 * a stack trace is not a feature on a phone. Measured on 0.2.2-rc.5:
 *
 *   payload node_modules  1.0 GB -> 356.6 MB (437 MB sources + 16 MB tests/docs)
 *   payload zip           241 MB -> 111.4 MB (54% smaller; HAP 388 -> 277 MB)
 *
 * Safety rule: delete by *extension only*, never by directory. Plenty of
 * packages keep runtime JS under a `src/` folder (`debug` = src/index.js,
 * `ecdsa-sig-formatter` = src/*.js) and some `exports` maps point at `.ts`
 * paths for type resolution — the extension check keeps every `.js`, `.cjs`,
 * `.mjs`, `.json` and license file exactly where it is.
 *
 * Proof required after touching this list: `--skip-pack` staging then the ACP
 * initialize smoke (plugins mount, `agentInfo` returns), the plugin unit
 * suites, and one on-device boot. `HARMONYGO_PAYLOAD_KEEP_SOURCES=1` restores
 * the full tree when a debugger needs the maps.
 */
function stripNonRuntimeFiles() {
  if (process.env.HARMONYGO_PAYLOAD_KEEP_SOURCES === '1') {
    process.stdout.write('kept sources and sourcemaps (HARMONYGO_PAYLOAD_KEEP_SOURCES=1)\n')
    return
  }
  // `.ts` covers `.d.ts` (extname returns the last dot) and the `.cts`/`.mts`
  // spellings of the same thing; `.pdb` are Windows debug symbols that travel
  // inside a dependency's prebuilt folder.
  //
  // Markdown stays. It looks like documentation, but `dsh-skill-*` ship their
  // `SKILL.md` under `assets/` and the host reads those files at runtime — the
  // `/skill` slash command went empty the first time this list included `.md`
  // (16 MB of READMEs is not worth that class of bug).
  const doomedExtensions = new Set(['.map', '.ts', '.cts', '.mts', '.pdb'])
  let freed = 0
  let removed = 0

  function sweep(dir) {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const full = join(dir, entry.name)
      if (entry.isDirectory()) {
        sweep(full)
        continue
      }
      const dot = entry.name.lastIndexOf('.')
      // Dotfiles (`.npmignore`) have no name before the dot; leave them alone.
      if (dot <= 0 || !doomedExtensions.has(entry.name.slice(dot))) {
        continue
      }
      freed += statSync(full).size
      rmSync(full, { force: true })
      removed += 1
    }
  }

  for (const root of ['node_modules', 'profile-ohos']) {
    const target = join(STAGING, root)
    if (existsSync(target)) {
      sweep(target)
    }
  }
  process.stdout.write(
    `stripped ${removed} non-runtime files (${Math.round(freed / 1048576)} MB of sources, maps, typedefs)\n`
  )
}

/**
 * Drop test suites, fixtures and package docs that nothing on the device reads.
 *
 * Measured on 0.2.2-rc.5 after the extension pass: 6.5 MB of `test/` trees
 * (`@mixmark-io/domino/test` alone is 5.8 MB / 959 files), 6.8 MB of
 * `@deepseek-ai/dsh/docs` (the package's own user handbook — no `lib/*.js`
 * references it), and ~0.7 MB of `*.test.js` next to compiled output.
 *
 * The one thing that must survive: anything under a `skills/` directory.
 * `dsh-agent-preset/skills/dsh-doc/templates/<template>/docs` looks exactly
 * like documentation, but it is template *content* a skill materialises for
 * the user — same class of trap as `SKILL.md` (see the comment above). Skip
 * the whole `skills/` subtree rather than special-casing names.
 *
 * Our own plugin tests live under `profile-ohos/`, which this pass never
 * touches, so `scripts/test.sh unit` keeps running them from the staged tree.
 */
function stripTestAndDocTrees() {
  if (process.env.HARMONYGO_PAYLOAD_KEEP_TESTS === '1') {
    process.stdout.write('kept package tests and docs (HARMONYGO_PAYLOAD_KEEP_TESTS=1)\n')
    return
  }
  // Directory names that are never loaded by the runtime. `docs` is safe here
  // because `skills/` is skipped wholesale below.
  const doomedDirs = new Set([
    'test', 'tests', '__tests__', 'spec', 'benchmark', 'benchmarks',
    'coverage', '.github', 'docs'
  ])
  const testFile = /\.(test|spec)\.(js|mjs|cjs)$/
  let freed = 0
  let removedFiles = 0
  let removedDirs = 0

  function sweep(dir, segments) {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const full = join(dir, entry.name)
      // `skills/` holds skill assets the model can materialise verbatim.
      if (entry.isDirectory() && entry.name === 'skills') {
        continue
      }
      if (entry.isDirectory()) {
        if (doomedDirs.has(entry.name)) {
          freed += dirSize(full)
          rmSync(full, { recursive: true, force: true })
          removedDirs += 1
          continue
        }
        sweep(full, segments.concat(entry.name))
        continue
      }
      if (testFile.test(entry.name)) {
        freed += statSync(full).size
        rmSync(full, { force: true })
        removedFiles += 1
      }
    }
  }

  const modules = join(STAGING, 'node_modules')
  if (existsSync(modules)) {
    sweep(modules, [])
  }
  process.stdout.write(
    `stripped ${removedDirs} test/doc directories and ${removedFiles} test files (${Math.round(freed / 1048576)} MB)\n`
  )
}

function dirSize(dir) {
  let total = 0
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, entry.name)
    total += entry.isDirectory() ? dirSize(full) : statSync(full).size
  }
  return total
}

function verify() {
  const entry = join(STAGING, 'node_modules', '@deepseek-ai', 'dsh', 'lib', 'bin.js')
  if (!existsSync(entry)) {
    throw new Error(`dsh entry missing after install: ${entry}`)
  }
  const pkg = JSON.parse(readFileSync(join(STAGING, 'node_modules', '@deepseek-ai', 'dsh', 'package.json'), 'utf8'))
  process.stdout.write(`dsh ${pkg.version} staged at ${STAGING}\n`)
  return pkg.version
}

function pack() {
  mkdirSync(dirname(OUT), { recursive: true })
  rmSync(OUT, { force: true })
  // -y keeps symlinks as links; npm trees are link-free, so -r is enough.
  run('zip', ['-r', '-q', '-9', OUT, '.'], STAGING)
  const bytes = execFileSync('du', ['-h', OUT]).toString().trim()
  process.stdout.write(`payload written: ${OUT} (${bytes.split('\t')[0]})\n`)
}

prepareStaging()
stageHost()
stageProfileTemplate()
stageDocs()
pruneForeignPlatformPackages()
stripNonRuntimeFiles()
stripTestAndDocTrees()
patchNodeModules()
patchReadFence()
const version = verify()
if (skipPack) {
  process.stdout.write(`\ndone — dsh ${version} staged at ${STAGING} (--skip-pack, no zip)\n`)
  process.stdout.write('next: bash scripts/test.sh unit (payload plugin suites)\n')
} else {
  pack()
  process.stdout.write(`\ndone — dsh ${version} packaged for HarmonyOS\n`)
  process.stdout.write('next: hvigorw assembleHap (or Build > Build Hap(s) in DevEco Studio)\n')
}
