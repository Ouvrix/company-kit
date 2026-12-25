#!/usr/bin/env node
// Repo to Board, one way (one-folder-every-agent S11.5, ADR 0024). Run from the company repo's top
// folder by .github/workflows/job-sync.yml on a push to main that changes a job file. It reads every
// 01-agents/<role>/jobs/<key>/CONTEXT.md at HEAD, parses each front matter, and posts them all to
// the Board's POST /api/job-definitions/<client>/sync with the OUVRIX_JOB_TOKEN secret. The Board
// writes each job from its file, retires a job with no file, and refuses a job with no objective or
// proof. Exit 1 when the Board refuses the sync or a job (other than one whose owner is not a Board
// coworker, which is listed only), so the Action's red X shows it.
import { readdirSync, readFileSync, existsSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

// The kit's job front matter is one `field: value` per line. A double-quoted value is read as JSON,
// a single-quoted one as YAML reads it, true and false as booleans, anything else as written. `steps` is
// a one-line JSON list, e.g. steps: ["Read the inbox", "Draft each reply"].
// A file without it sends the numbered list under its `## Steps` heading.
export function parseJobFile(text) {
  const m = /^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(text);
  if (!m) return null;
  const fields = {};
  for (const line of m[1].split(/\r?\n/)) {
    const f = /^([a-z_][a-z0-9_]*):[ \t]*(.*?)[ \t]*$/.exec(line);
    if (!f) continue;
    let v = f[2];
    if (v.startsWith('"') && v.endsWith('"') && v.length > 1) {
      try { v = JSON.parse(v); } catch { v = v.slice(1, -1); }
    } else if (v.startsWith("'") && v.endsWith("'") && v.length > 1) v = v.slice(1, -1).replaceAll("''", "'");
    else if (v === 'true' || v === 'false') v = v === 'true';
    else if (f[1] === 'steps' && v.startsWith('[')) {
      // A list that does not read is sent as written, so the Board warns about it.
      try { v = JSON.parse(v); } catch {}
    }
    fields[f[1]] = v;
  }
  return fields;
}

// The numbered list under the file's `## Steps` heading, where the Board writes a new job's steps. A
// wrapped or indented line belongs to the step above it.
export function parseBodySteps(text) {
  const steps = [];
  let inSteps = false, open = false, blank = false;
  for (const line of text.split(/\r?\n/)) {
    if (/^#{1,6} /.test(line)) {
      if (/^##? /.test(line)) inSteps = /^## Steps[ \t]*$/.test(line);
      open = false;
      continue;
    }
    if (!inSteps) continue;
    const item = /^\d+[.)][ \t]+(.*)$/.exec(line);
    if (item) { steps.push(item[1].trim()); open = true; blank = false; }
    else if (!line.trim()) blank = true;
    else if (open && (!blank || /^[ \t]/.test(line))) { steps[steps.length - 1] += ` ${line.trim()}`; blank = false; }
    else open = false;
  }
  return steps;
}

export function collectJobs(root) {
  const jobs = [];
  const agents = join(root, '01-agents');
  if (!existsSync(agents)) return jobs;
  for (const role of readdirSync(agents, { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name).sort()) {
    const dir = join(agents, role, 'jobs');
    if (!existsSync(dir)) continue;
    // The role's own CONTEXT.md front matter names its Board coworker (`coworker: <key>`); the Board
    // refuses a job whose owner is not that coworker.
    const roleFile = join(agents, role, 'CONTEXT.md');
    const coworker = existsSync(roleFile) ? parseJobFile(readFileSync(roleFile, 'utf8'))?.coworker : undefined;
    for (const key of readdirSync(dir, { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name).sort()) {
      const file = join(dir, key, 'CONTEXT.md');
      if (!existsSync(file)) continue;
      const text = readFileSync(file, 'utf8');
      const fields = parseJobFile(text);
      // Front matter `steps` wins. A list the Board cannot store is sent too, so the Board warns.
      const steps = fields && fields.steps === undefined ? parseBodySteps(text) : [];
      jobs.push({ ...(fields || {}), ...(steps.length ? { steps } : {}), ...(coworker ? { coworker: String(coworker) } : {}), key: fields?.key ?? key, path: `01-agents/${role}/jobs/${key}/CONTEXT.md` });
    }
  }
  return jobs;
}

async function main() {
  const { OUVRIX_BOARD = 'https://app.ouvrix.com', OUVRIX_CLIENT, OUVRIX_JOB_TOKEN } = process.env;
  if (!OUVRIX_CLIENT || !OUVRIX_JOB_TOKEN) {
    console.error('job-sync: set the OUVRIX_CLIENT variable and the OUVRIX_JOB_TOKEN secret (Board: Team > Jobs in your repo).');
    process.exit(1);
  }
  const git = (...args) => execFileSync('git', args, { encoding: 'utf8' }).trim();
  const body = { commit: git('rev-parse', 'HEAD'), committed_at: git('show', '-s', '--format=%cI', 'HEAD'), jobs: collectJobs('.') };
  const res = await fetch(`${OUVRIX_BOARD}/api/job-definitions/${encodeURIComponent(OUVRIX_CLIENT)}/sync`, {
    method: 'POST', headers: { Authorization: `Bearer ${OUVRIX_JOB_TOKEN}`, 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  });
  const answer = await res.text();
  if (!res.ok) {
    console.error(`job-sync: the Board answered ${res.status}: ${answer.slice(0, 300)}`);
    process.exit(1);
  }
  const { synced = [], refused = [], retired = [], warnings = [] } = JSON.parse(answer);
  console.log(`job-sync: ${body.commit.slice(0, 7)} synced ${synced.length}: ${synced.join(' ') || '-'}; retired ${retired.length}: ${retired.join(' ') || '-'}`);
  for (const w of warnings) console.log(`job-sync: warning ${w.path || w.key}: ${w.reason}`);
  for (const r of refused) console.log(`job-sync: refused ${r.path || r.key}: ${r.reason}`);
  if (refused.some((r) => r.reason !== 'unknown_owner')) process.exit(1);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) await main();
