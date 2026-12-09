import { execFileSync } from 'node:child_process';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  buildCommand,
  composePrompt,
  formatCommand,
  isMain,
  parseFrontmatter,
  parseGoArgs,
  readSettings,
  resolvePrompt,
  // @ts-expect-error plain .mjs CLI, no type declarations
} from '../bin/calendrome.mjs';

/**
 * `calendrome go` (#220): the pure parts of the launcher, plus one
 * --dry-run spawn through the real entry point. No test ever starts
 * claude.
 */
const SCRIPT = join(process.cwd(), 'bin', 'calendrome.mjs');

const SAMPLE = `---
orchestrator_model: opus
worker_model: "sonnet"
orchestrator_effort: High   # case does not matter
gui_autostart: false
default_session: week
calendrome_repo_path: ~/dev/tools/calendrome
project_prefixes:
  - prefix: ACME
    project_id: acme
---

# Calendrome Settings

worker_model: not-a-setting (body is ignored)
`;

describe('calendrome CLI: frontmatter', () => {
  it('reads flat key: value pairs, strips quotes and trailing comments', () => {
    const fm = parseFrontmatter(SAMPLE);
    expect(fm.orchestrator_model).toBe('opus');
    expect(fm.worker_model).toBe('sonnet');
    expect(fm.orchestrator_effort).toBe('High');
    expect(fm.gui_autostart).toBe('false');
    expect(fm.calendrome_repo_path).toBe('~/dev/tools/calendrome');
  });

  it('ignores nested lists and the markdown body', () => {
    const fm = parseFrontmatter(SAMPLE);
    expect(fm.prefix).toBeUndefined();
    expect(fm.project_id).toBeUndefined();
    expect(fm.worker_model).toBe('sonnet');
  });

  it('returns {} for missing, empty or unterminated frontmatter', () => {
    expect(parseFrontmatter('')).toEqual({});
    expect(parseFrontmatter(undefined)).toEqual({});
    expect(parseFrontmatter('# just notes\nworker_model: x')).toEqual({});
    expect(parseFrontmatter('---\nworker_model: x\n')).toEqual({});
  });

  it('skips keys with empty values', () => {
    expect(parseFrontmatter('---\norchestrator_model:\nworker_model: ""\n---\n')).toEqual({});
  });
});

describe('calendrome CLI: settings', () => {
  it('maps the launcher keys with validation and defaults', () => {
    expect(readSettings(SAMPLE)).toEqual({
      orchestratorModel: 'opus',
      orchestratorEffort: 'high',
      workerModel: 'sonnet',
      guiAutostart: false,
      defaultSession: 'week',
    });
  });

  it('defaults everything when the file is missing', () => {
    expect(readSettings('')).toEqual({
      orchestratorModel: undefined,
      orchestratorEffort: undefined,
      workerModel: undefined,
      guiAutostart: true,
      defaultSession: 'today',
    });
  });

  it('drops an unknown effort and an unknown default_session', () => {
    const s = readSettings('---\norchestrator_effort: turbo\ndefault_session: tomorrow\n---\n');
    expect(s.orchestratorEffort).toBeUndefined();
    expect(s.defaultSession).toBe('today');
  });

  it('reads gui_autostart spellings', () => {
    for (const v of ['false', 'no', 'off', '0', 'False']) {
      expect(readSettings(`---\ngui_autostart: ${v}\n---\n`).guiAutostart).toBe(false);
    }
    for (const v of ['true', 'yes', 'on', '1', 'maybe']) {
      expect(readSettings(`---\ngui_autostart: ${v}\n---\n`).guiAutostart).toBe(true);
    }
  });
});

describe('calendrome CLI: arguments', () => {
  const defaults = readSettings('');

  it('splits flags from the session words', () => {
    expect(parseGoArgs(['today', '--dry-run'])).toEqual({ words: ['today'], dryRun: true, help: false });
    expect(parseGoArgs(['--dry-run', 'plan', 'my', 'day'])).toEqual({
      words: ['plan', 'my', 'day'],
      dryRun: true,
      help: false,
    });
    expect(parseGoArgs(['-h'])).toEqual({ words: [], dryRun: false, help: true });
  });

  it('maps today and week to the skills, case-insensitively', () => {
    expect(resolvePrompt(['today'], defaults)).toBe('/calendrome:today');
    expect(resolvePrompt(['Week'], defaults)).toBe('/calendrome:week');
  });

  it('passes free text through verbatim, joined', () => {
    expect(resolvePrompt(['plan tomorrow around the dentist'], defaults)).toBe(
      'plan tomorrow around the dentist',
    );
    expect(resolvePrompt(['plan', 'my', 'week'], defaults)).toBe('plan my week');
    // "today" inside a sentence is free text, not the skill
    expect(resolvePrompt(['today', 'is', 'light'], defaults)).toBe('today is light');
  });

  it('uses default_session when nothing is asked', () => {
    expect(resolvePrompt([], defaults)).toBe('/calendrome:today');
    expect(resolvePrompt([], readSettings('---\ndefault_session: week\n---\n'))).toBe('/calendrome:week');
    expect(resolvePrompt([], readSettings('---\ndefault_session: none\n---\n'))).toBeNull();
  });
});

describe('calendrome CLI: command', () => {
  const promptFile = '/home/u/.calendrome/orchestrator-prompt.md';

  it('builds the full claude invocation from settings', () => {
    const cmd = buildCommand({
      settings: readSettings(SAMPLE),
      promptFile,
      prompt: '/calendrome:today',
      date: '2026-12-08',
    });
    expect(cmd).toEqual({
      cmd: 'claude',
      args: [
        '--name',
        'calendrome-2026-12-08',
        '--model',
        'opus',
        '--effort',
        'high',
        '--append-system-prompt-file',
        promptFile,
        '/calendrome:today',
      ],
    });
  });

  it('omits flags whose settings are unset and the prompt when none', () => {
    const cmd = buildCommand({ settings: readSettings(''), promptFile, prompt: null, date: '2026-12-08' });
    expect(cmd.args).toEqual([
      '--name',
      'calendrome-2026-12-08',
      '--append-system-prompt-file',
      promptFile,
    ]);
  });

  it('formats a shell-safe one-liner', () => {
    const cmd = buildCommand({
      settings: readSettings(''),
      promptFile,
      prompt: "plan tomorrow; it's light",
      date: '2026-12-08',
    });
    expect(formatCommand(cmd)).toBe(
      `claude --name calendrome-2026-12-08 --append-system-prompt-file ${promptFile} 'plan tomorrow; it'\\''s light'`,
    );
  });

  it('composes the prompt with the worker model and GUI setting', () => {
    const text = composePrompt('# Orchestrator\n\nBody.\n', readSettings(SAMPLE), {
      date: '2026-12-08',
      prompt: '/calendrome:week',
    });
    expect(text.startsWith('# Orchestrator\n\nBody.\n\n## Session configuration')).toBe(true);
    expect(text).toContain('Worker model: `sonnet`');
    expect(text).toContain('calendrome-scout and calendrome-runner');
    expect(text).toContain('GUI autostart: off');
    expect(text).toContain('First prompt: `/calendrome:week`');
    expect(text).toContain('Date: 2026-12-08');
  });

  it('says when no worker model is set and the GUI is on', () => {
    const text = composePrompt('base', readSettings(''), { date: '2026-12-08', prompt: null });
    expect(text).toContain('Worker model: not set');
    expect(text).toContain('GUI autostart: on');
    expect(text).not.toContain('First prompt');
  });
});

describe('calendrome CLI: entry point', () => {
  it('recognizes itself through a symlink (npm link) and by direct path', () => {
    const url = pathToFileURL(SCRIPT).href;
    expect(isMain(SCRIPT, url)).toBe(true);
    expect(isMain('/somewhere/else.mjs', url)).toBe(false);
    expect(isMain(undefined, url)).toBe(false);
  });

  it('--dry-run prints the command and never runs claude', () => {
    const dir = mkdtempSync(join(tmpdir(), 'calendrome-cli-'));
    const settings = join(dir, 'calendrome.local.md');
    writeFileSync(settings, SAMPLE);
    const out = execFileSync(process.execPath, [SCRIPT, 'go', 'today', '--dry-run'], {
      encoding: 'utf8',
      env: {
        ...process.env,
        CALENDROME_SETTINGS_FILE: settings,
        CALENDROME_PROMPT_FILE: join(dir, 'prompt.md'),
        PATH: dir, // no claude here; a real spawn would fail loudly
      },
    });
    const [command] = out.split('\n');
    expect(command).toMatch(/^claude --name calendrome-\d{4}-\d{2}-\d{2} --model opus --effort high --append-system-prompt-file /);
    expect(command.endsWith(' /calendrome:today')).toBe(true);
    expect(out).toContain(`# settings: ${settings}`);
  });

  it('prints usage and exits 1 with no subcommand', () => {
    let status = 0;
    let stdout = '';
    try {
      execFileSync(process.execPath, [SCRIPT], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
    } catch (e) {
      status = (e as { status: number }).status;
      stdout = (e as { stdout: string }).stdout;
    }
    expect(status).toBe(1);
    expect(stdout).toContain('Usage:');
  });
});
