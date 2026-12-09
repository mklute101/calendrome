#!/usr/bin/env node
// calendrome CLI: start a Claude Code session pre-configured as the
// calendrome orchestrator (#220).
//
//   calendrome go [today|week|<free text>] [--dry-run]
//
// Instead of opening claude, typing /calendrome:today and waiting, one
// command runs `claude` with the session named, the orchestrator model
// and effort set, the orchestrator prompt appended to the system prompt
// (plugin/orchestrator.md plus a session block naming the worker model
// and GUI setting), and the requested skill as the initial prompt.
//
// Settings come from the frontmatter of ~/.claude/calendrome.local.md,
// the same file the plugin skills and the gui-autostart hook read, and
// every key is optional:
//
//   orchestrator_model: opus          -> claude --model opus
//   orchestrator_effort: high         -> claude --effort high
//   worker_model: sonnet              -> named in the appended prompt for
//                                        the calendrome-scout / -runner
//                                        subagents
//   gui_autostart: false              -> the hook leaves the GUI alone;
//                                        stated in the appended prompt
//   default_session: today|week|none  -> what `calendrome go` with no
//                                        argument starts (default today)
//
// The composed prompt is written to ~/.calendrome/orchestrator-prompt.md
// (next to the GUI PID sidecar) so --append-system-prompt-file has a
// stable path to read. --dry-run prints the exact command and exits.
//
// No dependencies beyond node. Node has no execve, so `claude` runs as a
// child with inherited stdio; the parent ignores SIGINT (the terminal
// delivers it to claude directly, which handles it as a cancel) and
// forwards SIGTERM/SIGHUP, then exits with claude's status.

import { spawn } from 'node:child_process';
import { mkdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const SESSIONS = { today: '/calendrome:today', week: '/calendrome:week' };
const EFFORTS = ['low', 'medium', 'high', 'xhigh', 'max'];

export const USAGE = `calendrome - start a Claude Code session as the calendrome orchestrator

Usage:
  calendrome go [today|week|<free text>] [--dry-run]
  calendrome --help

Subcommands:
  go            Run claude with the orchestrator prompt, the models and
                effort from ~/.claude/calendrome.local.md, and the
                requested skill as the first prompt. With no argument
                the settings' default_session decides (default: today).
                Free text becomes the first prompt verbatim.

Flags:
  --dry-run     Print the claude command instead of running it.
  -h, --help    Show this help.

Settings (frontmatter keys in ~/.claude/calendrome.local.md, all optional):
  orchestrator_model    passed as --model
  orchestrator_effort   passed as --effort (low|medium|high|xhigh|max)
  worker_model          model the orchestrator delegates subagents with
  gui_autostart         false keeps the planner skills from starting the GUI
  default_session       today|week|none; what a bare \`calendrome go\` starts
`;

/**
 * Parse the YAML frontmatter of a settings file the lightweight way the
 * gui-autostart hook does: one `key: value` per line between the first
 * two `---` lines, quotes stripped, comments after the value dropped.
 * Nested keys and lists are skipped; the markdown body is ignored.
 * Returns {} for text without a frontmatter block.
 */
export function parseFrontmatter(text) {
  const out = {};
  const m = /^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(text ?? '');
  if (!m) return out;
  for (const line of m[1].split(/\r?\n/)) {
    const kv = /^([A-Za-z_][\w-]*):\s*(.*)$/.exec(line);
    if (!kv) continue;
    let value = kv[2].trim();
    const quoted = /^(["'])(.*)\1\s*(?:#.*)?$/.exec(value);
    if (quoted) value = quoted[2];
    else value = value.replace(/\s+#.*$/, '').trim();
    if (value === '') continue;
    out[kv[1]] = value;
  }
  return out;
}

function asBool(value, fallback) {
  if (value === undefined) return fallback;
  if (/^(true|yes|on|1)$/i.test(value)) return true;
  if (/^(false|no|off|0)$/i.test(value)) return false;
  return fallback;
}

/**
 * Launcher settings from the settings file text. Unknown or malformed
 * values fall back to the defaults rather than failing the launch.
 */
export function readSettings(text) {
  const fm = parseFrontmatter(text);
  const effort = fm.orchestrator_effort?.toLowerCase();
  const session = fm.default_session?.toLowerCase();
  return {
    orchestratorModel: fm.orchestrator_model,
    orchestratorEffort: EFFORTS.includes(effort) ? effort : undefined,
    workerModel: fm.worker_model,
    guiAutostart: asBool(fm.gui_autostart, true),
    defaultSession: session === 'week' || session === 'none' ? session : 'today',
  };
}

/**
 * Split `go` arguments into { words, dryRun, help }. Flags are taken
 * anywhere; the remaining words are the session request.
 */
export function parseGoArgs(args) {
  const words = [];
  let dryRun = false;
  let help = false;
  for (const a of args) {
    if (a === '--dry-run') dryRun = true;
    else if (a === '-h' || a === '--help') help = true;
    else words.push(a);
  }
  return { words, dryRun, help };
}

/**
 * The first prompt for the session: `/calendrome:today` or
 * `/calendrome:week` for the named sessions, the words joined for free
 * text, the settings default when nothing was asked, or null when the
 * default is `none`.
 */
export function resolvePrompt(words, settings) {
  if (words.length === 1 && SESSIONS[words[0].toLowerCase()]) {
    return SESSIONS[words[0].toLowerCase()];
  }
  if (words.length > 0) return words.join(' ');
  if (settings.defaultSession === 'none') return null;
  return SESSIONS[settings.defaultSession];
}

/** Local calendar date, YYYY-MM-DD, for the session name. */
export function localDate(d = new Date()) {
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

/**
 * The full appended system prompt: the shipped orchestrator text plus a
 * session block with what only the launcher knows at start time.
 */
export function composePrompt(baseText, settings, { date, prompt } = {}) {
  const lines = ['## Session configuration', ''];
  lines.push(`- Date: ${date ?? localDate()}`);
  lines.push(
    settings.workerModel
      ? `- Worker model: \`${settings.workerModel}\`. Run calendrome-scout and calendrome-runner with this model.`
      : '- Worker model: not set; subagents use their agent definition model.',
  );
  lines.push(
    settings.guiAutostart
      ? '- GUI autostart: on. The planner skills start the week-view GUI when they run.'
      : '- GUI autostart: off (`gui_autostart: false`). Do not start the GUI unless asked.',
  );
  if (prompt) lines.push(`- First prompt: \`${prompt}\``);
  return `${baseText.trimEnd()}\n\n${lines.join('\n')}\n`;
}

/**
 * The claude invocation as { cmd, args }. Only settings that are set add
 * a flag; the prompt file is always appended; the first prompt is the
 * positional argument when there is one.
 */
export function buildCommand({ settings, promptFile, prompt, date }) {
  const args = ['--name', `calendrome-${date ?? localDate()}`];
  if (settings.orchestratorModel) args.push('--model', settings.orchestratorModel);
  if (settings.orchestratorEffort) args.push('--effort', settings.orchestratorEffort);
  args.push('--append-system-prompt-file', promptFile);
  if (prompt) args.push(prompt);
  return { cmd: 'claude', args };
}

/** Shell-quoted one-liner of a command, for --dry-run output. */
export function formatCommand({ cmd, args }) {
  const q = (s) => (/^[\w./:@=+-]+$/.test(s) ? s : `'${s.replace(/'/g, `'\\''`)}'`);
  return [cmd, ...args].map(q).join(' ');
}

const here = dirname(fileURLToPath(import.meta.url));
const ORCHESTRATOR_MD = join(here, '..', 'plugin', 'orchestrator.md');

function settingsPath() {
  return process.env.CALENDROME_SETTINGS_FILE ?? join(homedir(), '.claude', 'calendrome.local.md');
}

function promptFilePath() {
  return process.env.CALENDROME_PROMPT_FILE ?? join(homedir(), '.calendrome', 'orchestrator-prompt.md');
}

function readOptional(path) {
  try {
    return readFileSync(path, 'utf8');
  } catch {
    return '';
  }
}

function run({ cmd, args }) {
  return new Promise((res) => {
    const child = spawn(cmd, args, { stdio: 'inherit', shell: process.platform === 'win32' });
    // The terminal delivers Ctrl-C to claude as well; it cancels, we wait.
    process.on('SIGINT', () => {});
    for (const sig of ['SIGTERM', 'SIGHUP']) process.on(sig, () => child.kill(sig));
    child.on('error', (err) => {
      if (err.code === 'ENOENT') {
        console.error('calendrome: `claude` is not on PATH. Install Claude Code first.');
        res(127);
      } else {
        console.error(`calendrome: could not start claude: ${err.message}`);
        res(1);
      }
    });
    child.on('exit', (code, signal) => res(signal ? 1 : (code ?? 1)));
  });
}

async function go(args) {
  const { words, dryRun, help } = parseGoArgs(args);
  if (help) {
    process.stdout.write(USAGE);
    return 0;
  }
  const settings = readSettings(readOptional(settingsPath()));
  const prompt = resolvePrompt(words, settings);
  const date = localDate();
  const promptFile = promptFilePath();
  const base = readOptional(ORCHESTRATOR_MD);
  if (!base) {
    console.error(`calendrome: orchestrator prompt missing at ${ORCHESTRATOR_MD}`);
    return 2;
  }
  const text = composePrompt(base, settings, { date, prompt });
  const command = buildCommand({ settings, promptFile, prompt, date });

  if (dryRun) {
    console.log(formatCommand(command));
    console.log(`# settings: ${settingsPath()}`);
    console.log(`# prompt file: ${promptFile} (${text.split('\n').length} lines; written on a real run)`);
    return 0;
  }
  mkdirSync(dirname(promptFile), { recursive: true });
  writeFileSync(promptFile, text, 'utf8');
  return run(command);
}

export async function main(argv) {
  const [sub, ...rest] = argv;
  if (!sub || sub === '-h' || sub === '--help' || sub === 'help') {
    process.stdout.write(USAGE);
    return sub ? 0 : 1;
  }
  if (sub === 'go') return go(rest);
  console.error(`calendrome: unknown subcommand '${sub}'\n`);
  process.stderr.write(USAGE);
  return 1;
}

/**
 * True when this file is the script node was asked to run, through a
 * symlink too: `npm link` installs bin/calendrome.mjs as a symlink on
 * PATH, and node keeps the symlink path in process.argv[1] while
 * import.meta.url is the real file.
 */
export function isMain(argv1, selfUrl) {
  if (!argv1) return false;
  const self = fileURLToPath(selfUrl);
  try {
    return realpathSync(argv1) === realpathSync(self);
  } catch {
    return resolve(argv1) === self;
  }
}

if (isMain(process.argv[1], import.meta.url)) {
  main(process.argv.slice(2)).then(
    (code) => process.exit(code),
    (err) => {
      console.error(`calendrome: ${err?.message ?? err}`);
      process.exit(1);
    },
  );
}
