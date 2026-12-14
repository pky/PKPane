import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect } from 'e2e';
import { breadcrumbs, clickToolbarButton, fileList, openFolder, openWorkspace, test } from './fixture.ts';

test('R10 フォルダに入り、戻る、親フォルダへ移動する', async ({ app, screen, desktop, workspace }) => {
  const outer = join(workspace, 'outer');
  const inner = join(outer, 'inner');
  mkdirSync(inner, { recursive: true });
  writeFileSync(join(workspace, 'root.txt'), 'root fixture\n');
  writeFileSync(join(outer, 'outer.txt'), 'outer fixture\n');
  writeFileSync(join(inner, 'inner.txt'), 'inner fixture\n');
  const fixtures = { app, screen, desktop };
  await openWorkspace(fixtures);

  await openFolder(fixtures, 'outer');
  await expect(breadcrumbs(screen)).toHaveAccessibleName(/\/regression-workspace\/outer$/);
  await expect(fileList(screen).getByText('outer.txt')).toBeVisible();
  await openFolder(fixtures, 'inner');
  await expect(breadcrumbs(screen)).toHaveAccessibleName(/\/regression-workspace\/outer\/inner$/);
  await expect(fileList(screen).getByText('inner.txt')).toBeVisible();

  await clickToolbarButton(screen, 'chevron.backward');
  await expect(breadcrumbs(screen)).toHaveAccessibleName(/\/regression-workspace\/outer$/);
  await expect(fileList(screen).getByText('outer.txt')).toBeVisible();
  await clickToolbarButton(screen, 'chevron.up');
  await expect(breadcrumbs(screen)).toHaveAccessibleName(/\/regression-workspace$/);
  await expect(fileList(screen).getByText('root.txt')).toBeVisible();

  expect(readFileSync(join(workspace, 'root.txt'), 'utf8')).toBe('root fixture\n');
  expect(readFileSync(join(outer, 'outer.txt'), 'utf8')).toBe('outer fixture\n');
  expect(readFileSync(join(inner, 'inner.txt'), 'utf8')).toBe('inner fixture\n');
  await app.screenshot('R10');
});

test('R11 検索で一覧を絞り込む', async ({ app, screen, desktop, workspace }) => {
  const match = 'needle.txt';
  const other = 'unrelated.txt';
  writeFileSync(join(workspace, match), 'matching file\n');
  writeFileSync(join(workspace, other), 'other file\n');
  await openWorkspace({ app, screen, desktop });

  const list = fileList(screen);
  await expect(list.getByText(match)).toBeVisible();
  await expect(list.getByText(other)).toBeVisible();
  await desktop.keyboard.press('Control+s');
  const query = screen.getByRole('textbox', 'ファイルを検索');
  await expect(query).toBeFocused();
  await desktop.keyboard.type('needle');

  await expect(screen.getByText('検索結果 1件')).toBeVisible();
  await expect(list.getByText(match)).toBeVisible();
  await expect(list.getByText(other)).toHaveCount(0);
  expect(readFileSync(join(workspace, match), 'utf8')).toBe('matching file\n');
  expect(readFileSync(join(workspace, other), 'utf8')).toBe('other file\n');
  await app.screenshot('R11');
});
