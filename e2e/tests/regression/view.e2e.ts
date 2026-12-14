import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect, type Screen } from 'e2e';
import { chooseToolbarMenuItem, fileList, openWorkspace, test } from './fixture.ts';

async function chooseViewMenuItem(screen: Screen, name: string) {
  await chooseToolbarMenuItem(screen, 'provider-browser-view-menu', name);
}

test('R08 表示形式をアイコン、リスト、カラムに切り替える', async ({ app, screen, desktop, workspace }) => {
  const name = 'views.txt';
  const path = join(workspace, name);
  const contents = 'same file in every view\n';
  writeFileSync(path, contents);
  await openWorkspace({ app, screen, desktop });

  await chooseViewMenuItem(screen, 'アイコン');
  const grid = screen.getByTestId('provider-browser-icon-grid');
  await expect(grid.getByTestId(`file-icon-${name}`)).toBeVisible();

  await chooseViewMenuItem(screen, 'リスト');
  await expect(fileList(screen).getByText(name)).toBeVisible();

  await chooseViewMenuItem(screen, 'カラム');
  const column = screen.getByTestId('provider-browser-column').getByTestId('file-browser-column-current');
  await expect(column.getByText(name)).toBeVisible();
  expect(readFileSync(path, 'utf8')).toBe(contents);
  await app.screenshot('R08');
});

test('R09 隠しファイルを表示する', async ({ app, screen, desktop, workspace }) => {
  const name = '.hidden.txt';
  const path = join(workspace, name);
  const contents = 'hidden fixture\n';
  writeFileSync(path, contents);
  writeFileSync(join(workspace, 'visible.txt'), 'visible fixture\n');
  await openWorkspace({ app, screen, desktop });

  await expect(fileList(screen).getByText('visible.txt')).toBeVisible();
  const hiddenFile = fileList(screen).getByText(name);
  await expect(hiddenFile).toHaveCount(0);
  expect(readFileSync(path, 'utf8')).toBe(contents);

  await chooseViewMenuItem(screen, '表示オプション...');
  await screen.getByRole('checkbox', /^(隠しファイルを表示|Show Hidden Files)$/).check();
  await screen.getByRole('button', /^(閉じる|Close)$/).click();

  await expect(hiddenFile).toBeVisible();
  expect(readFileSync(path, 'utf8')).toBe(contents);
  await app.screenshot('R09');
});
