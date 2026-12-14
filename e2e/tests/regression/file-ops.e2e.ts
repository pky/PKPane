import { existsSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect } from 'e2e';
import { chooseToolbarMenuItem, fileList, openWorkspace, selectItem, test } from './fixture.ts';

test('R01 新規フォルダを作る', async ({ app, screen, desktop, workspace }) => {
  const name = 'new-folder';
  await openWorkspace({ app, screen, desktop });

  await chooseToolbarMenuItem(screen, 'provider-browser-action-menu', '新規フォルダ');
  const dialog = screen.getByRole('dialog').filter({ has: screen.getByText('新規フォルダ') });
  const nameField = dialog.getByRole('textbox', '名前');
  await expect(nameField).toBeFocused();
  await desktop.keyboard.type(name);
  await expect(nameField).toHaveValue(name);
  await dialog.getByRole('button', '作成').click();

  await expect(fileList(screen).getByText(name)).toBeVisible();
  expect(statSync(join(workspace, name)).isDirectory()).toBe(true);
  await app.screenshot('R01');
});

test('R02 ファイルを改名する', async ({ app, screen, desktop, workspace }) => {
  const original = 'original.txt';
  const renamed = 'renamed.txt';
  const contents = 'rename me\n';
  writeFileSync(join(workspace, original), contents);
  await openWorkspace({ app, screen, desktop });

  await selectItem(screen, original);
  await desktop.keyboard.press('Enter');
  const name = screen.getByRole('textbox', '名前');
  // 既定の選択範囲は拡張子を除いた名前にかかる。
  await name.pressSequentially('renamed');
  await expect(name).toHaveValue(renamed);
  await screen.getByRole('button', /^(変更|Rename)$/).click();

  await expect(fileList(screen).getByText(renamed)).toBeVisible();
  await expect(fileList(screen).getByText(original)).toHaveCount(0);
  expect(readFileSync(join(workspace, renamed), 'utf8')).toBe(contents);
  expect(existsSync(join(workspace, original))).toBe(false);
  await app.screenshot('R02');
});
