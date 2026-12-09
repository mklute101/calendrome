import { describe, it, expect, beforeEach } from 'vitest';
import { freshDb } from './helpers/db.js';
import { createProject } from '../src/projects.js';
import {
  createTask,
  getTask,
  updateTask,
  listTasks,
  searchTasks,
  deleteTask,
  setTaskStatus,
  jiraKeysOf,
  titleTokens,
  findSimilarOpenTasks,
  createTaskGuarded,
  DuplicateTaskError,
} from '../src/tasks.js';

function setup() {
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME' });
  createProject(db, { id: 'hobby', name: 'Hobby', prefix: 'HOBBY' });
  return db;
}

describe('tasks', () => {
  it('createTask requires a valid project_id (FK enforced)', () => {
    const db = setup();
    expect(() =>
      createTask(db, { project_id: 'nope', title: 'x' }),
    ).toThrow();
  });

  it('createTask applies defaults', () => {
    const db = setup();
    const t = createTask(db, { project_id: 'acme', title: 'Write report' });
    expect(t.priority).toBe('LOW');
    expect(t.status).toBe('NEW');
    expect(t.duration_minutes).toBe(30);
    expect(t.project_id).toBe('acme');
    expect(t.title).toBe('Write report');
  });

  it('updateTask supports partial updates', () => {
    const db = setup();
    const t = createTask(db, { project_id: 'acme', title: 'X' });
    const updated = updateTask(db, t.id, {
      title: 'Y',
      duration_minutes: 60,
      priority: 'HIGH',
    });
    expect(updated.title).toBe('Y');
    expect(updated.duration_minutes).toBe(60);
    expect(updated.priority).toBe('HIGH');
    expect(updated.project_id).toBe('acme');
  });

  it('allows legal status transitions', () => {
    const db = setup();
    const t = createTask(db, { project_id: 'acme', title: 'X' });
    setTaskStatus(db, t.id, 'SCHEDULED');
    setTaskStatus(db, t.id, 'IN_PROGRESS');
    const done = setTaskStatus(db, t.id, 'COMPLETE');
    expect(done.status).toBe('COMPLETE');
  });

  it('rejects illegal status transitions (COMPLETE -> IN_PROGRESS)', () => {
    const db = setup();
    const t = createTask(db, { project_id: 'acme', title: 'X' });
    setTaskStatus(db, t.id, 'COMPLETE');
    expect(() => setTaskStatus(db, t.id, 'IN_PROGRESS')).toThrow();
  });

  it('listTasks filters by project, status, due_before', () => {
    const db = setup();
    createTask(db, { project_id: 'acme', title: 'A' });
    createTask(db, { project_id: 'acme', title: 'B', due: '2026-05-01T00:00:00Z' });
    createTask(db, { project_id: 'hobby', title: 'C' });

    expect(listTasks(db, { project_id: 'acme' }).length).toBe(2);
    expect(listTasks(db, { project_id: 'hobby' }).length).toBe(1);
    expect(listTasks(db, { status: 'NEW' }).length).toBe(3);
    expect(
      listTasks(db, { due_before: '2026-06-01T00:00:00Z' }).length,
    ).toBe(1);
  });

  it('searchTasks matches title and notes (case-insensitive LIKE)', () => {
    const db = setup();
    createTask(db, { project_id: 'acme', title: 'Memo draft', notes: null });
    createTask(db, {
      project_id: 'acme',
      title: 'Tune bike',
      notes: 'replace cassette',
    });

    expect(searchTasks(db, 'memo').length).toBe(1);
    expect(searchTasks(db, 'cassette').length).toBe(1);
    expect(searchTasks(db, 'MEMO').length).toBe(1);
    expect(searchTasks(db, 'nothing').length).toBe(0);
  });

  it('deleteTask soft-archives by default', () => {
    const db = setup();
    const t = createTask(db, { project_id: 'acme', title: 'X' });
    deleteTask(db, t.id);
    const after = getTask(db, t.id);
    expect(after).not.toBeNull();
    expect(after!.status).toBe('ARCHIVED');
  });
});

describe('resolve before create (#218)', () => {
  it('jiraKeysOf finds unique keys across title and notes', () => {
    expect(jiraKeysOf('ACME-42: Fix login', 'see ACME-42 and GLBX-7')).toEqual([
      'ACME-42',
      'GLBX-7',
    ]);
    expect(jiraKeysOf('no key here', null, undefined)).toEqual([]);
    // lowercase and bare numbers are not keys
    expect(jiraKeysOf('acme-42 and 2026-05')).toEqual([]);
  });

  it('titleTokens drops Jira keys, the project prefix, short words and stopwords', () => {
    expect(titleTokens('ACME-42: Fix the login bug for Acme', ['acme', 'ACME'])).toEqual([
      'fix',
      'login',
      'bug',
    ]);
  });

  it('findSimilarOpenTasks matches the same Jira key first, then title overlap', () => {
    const db = setup();
    const keyed = createTask(db, { project_id: 'acme', title: 'ACME-42: Fix login bug' });
    const worded = createTask(db, { project_id: 'acme', title: 'Login bug triage' });
    createTask(db, { project_id: 'acme', title: 'Quarterly invoice' });
    // one shared word out of three is not meaningful overlap
    createTask(db, { project_id: 'acme', title: 'Login page redesign' });
    // same key, other project: never similar
    createTask(db, { project_id: 'hobby', title: 'ACME-42 notes' });
    // same key, but closed
    const closed = createTask(db, { project_id: 'acme', title: 'ACME-42: old attempt' });
    setTaskStatus(db, closed.id, 'COMPLETE');

    const similar = findSimilarOpenTasks(db, {
      project_id: 'acme',
      title: 'ACME-42: login bug follow-up',
    });
    expect(similar.map((s) => [s.id, s.match])).toEqual([
      [keyed.id, 'jira_key'],
      [worded.id, 'title_overlap'],
    ]);
    expect(similar[0].shared_keys).toEqual(['ACME-42']);
    expect(similar[1].shared_tokens).toEqual(['login', 'bug']);
  });

  it('findSimilarOpenTasks sees a Jira key carried only in notes', () => {
    const db = setup();
    const t = createTask(db, {
      project_id: 'acme',
      title: 'theme.json cleanup',
      notes: 'Jira: ACME-7',
    });
    const similar = findSimilarOpenTasks(db, {
      project_id: 'acme',
      title: 'ACME-7: theme review',
    });
    expect(similar.map((s) => s.id)).toEqual([t.id]);
    expect(similar[0].match).toBe('jira_key');
  });

  it('createTaskGuarded refuses a duplicate open Jira key in the same project', () => {
    const db = setup();
    const existing = createTask(db, { project_id: 'acme', title: 'ACME-42: Fix login bug' });
    let err: unknown;
    try {
      createTaskGuarded(db, { project_id: 'acme', title: 'ACME-42: review the fix' });
    } catch (e) {
      err = e;
    }
    expect(err).toBeInstanceOf(DuplicateTaskError);
    const dup = err as DuplicateTaskError;
    expect(dup.message).toContain(`#${existing.id}`);
    expect(dup.message).toContain('ACME-42: Fix login bug');
    expect(dup.message).toContain(`place_task { task_id: ${existing.id} }`);
    expect(dup.existing.map((e) => e.id)).toEqual([existing.id]);
    expect(listTasks(db, { project_id: 'acme' }).length).toBe(1);
  });

  it('createTaskGuarded allows the duplicate with allow_duplicate and still reports it', () => {
    const db = setup();
    const existing = createTask(db, { project_id: 'acme', title: 'ACME-42: Fix login bug' });
    const r = createTaskGuarded(db, {
      project_id: 'acme',
      title: 'ACME-42: separate spike',
      allow_duplicate: true,
    });
    expect(r.task.id).not.toBe(existing.id);
    expect(r.similar_open_tasks.map((s) => s.id)).toEqual([existing.id]);
  });

  it('createTaskGuarded does not refuse across projects, for closed tasks, or for title overlap', () => {
    const db = setup();
    createTask(db, { project_id: 'hobby', title: 'ACME-42: read-up' });
    const done = createTask(db, { project_id: 'acme', title: 'ACME-42: shipped' });
    setTaskStatus(db, done.id, 'COMPLETE');
    const open = createTask(db, { project_id: 'acme', title: 'Login bug triage' });

    const r = createTaskGuarded(db, { project_id: 'acme', title: 'ACME-42: Fix login bug' });
    expect(r.task.title).toBe('ACME-42: Fix login bug');
    expect(r.similar_open_tasks.map((s) => [s.id, s.match])).toEqual([
      [open.id, 'title_overlap'],
    ]);
  });

  it('createTaskGuarded refuses when the title key matches an open task keyed only in notes', () => {
    const db = setup();
    createTask(db, { project_id: 'acme', title: 'theme.json cleanup', notes: 'Jira: ACME-7' });
    expect(() =>
      createTaskGuarded(db, { project_id: 'acme', title: 'ACME-7: theme review' }),
    ).toThrow(DuplicateTaskError);
  });

  it('createTaskGuarded only advises when the key is in the new task notes, not its title', () => {
    const db = setup();
    const related = createTask(db, { project_id: 'acme', title: 'ACME-41: Checkout flow' });
    const r = createTaskGuarded(db, {
      project_id: 'acme',
      title: 'ACME-43: Cart badge',
      notes: 'see ACME-41',
    });
    expect(r.task.title).toBe('ACME-43: Cart badge');
    expect(r.similar_open_tasks.map((s) => [s.id, s.match])).toEqual([
      [related.id, 'jira_key'],
    ]);
  });

  it('createTaskGuarded returns no similar tasks for unrelated work', () => {
    const db = setup();
    createTask(db, { project_id: 'acme', title: 'ACME-1: Quarterly invoice' });
    const r = createTaskGuarded(db, { project_id: 'acme', title: 'ACME-2: Deploy hotfix' });
    expect(r.similar_open_tasks).toEqual([]);
  });
});
