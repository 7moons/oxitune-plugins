import { describe, expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const workflow = readFileSync(join(import.meta.dir, '..', '.github', 'workflows', 'release.yml'), 'utf8');

describe('release.yml tags', () => {
  // Publishing a hand-run draft creates its tag; if that tag matched the push
  // filter the workflow would run again and fail on the existing release.
  test('a hand-run draft gets a tag that does not trigger the workflow again', () => {
    const filters = [...workflow.match(/tags: \[(.*)\]/)![1].matchAll(/'([^']+)'/g)].map((m) => m[1]);
    const made = workflow.match(/else tag="([^$"]+)\$/)![1];
    expect(filters.length).toBeGreaterThan(0);
    for (const filter of filters) expect(made.startsWith(filter.replace(/\*$/, ''))).toBe(false);
  });
});
