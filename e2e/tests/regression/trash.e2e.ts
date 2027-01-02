import { lstatSync, mkdirSync, readFileSync, readdirSync, readlinkSync, symlinkSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect } from 'e2e';
import { breadcrumbs, fileList, recreateFixtureDirectory, test } from './fixture.ts';

test('R12 ゴミ箱を空にする', async ({ app, screen, workspace }) => {
  // workspace フィクスチャが準備したルート直下に、起動引数で指定するホームを作る。
  const home = recreateFixtureDirectory('home');
  const kept = join(home, 'kept.txt');
  const target = join(workspace, 'target.txt');
  const trash = join(home, '.Trash');
  const file = join(trash, 'old.txt');
  const folder = join(trash, 'old-folder');
  const child = join(folder, 'child.txt');
  const link = join(trash, 'old-link');
  mkdirSync(trash);
  mkdirSync(folder);
  writeFileSync(kept, 'outside the trash\n');
  writeFileSync(target, 'link target\n');
  writeFileSync(file, 'old\n');
  writeFileSync(child, 'child\n');
  symlinkSync(target, link);

  await app.open();
  await screen.getByTestId('sidebar-location-trash').click();
  const listedFile = fileList(screen).getByText('old.txt');
  const listedFolder = fileList(screen).getByText('old-folder');
  const listedLink = fileList(screen).getByText('old-link');
  const emptyButton = screen.getByTestId('provider-browser-empty-trash');
  const dialog = screen.getByRole('dialog');

  async function openConfirmation() {
    // 実ユーザーのゴミ箱を消さないよう、操作のたびにテスト用のパスと一覧を確認する。
    await expect(breadcrumbs(screen)).toHaveAccessibleName(/\/PKPaneDesktopUITest\/home\/\.Trash$/);
    await expect(listedFile).toBeVisible();
    await expect(listedFolder).toBeVisible();
    await expect(listedLink).toBeVisible();
    await expect(emptyButton).toBeEnabled();
    await emptyButton.click();
    await expect(dialog.getByText('ゴミ箱を空にしますか？')).toBeVisible();
    await expect(dialog.getByText('3項目を完全に削除します。この操作は取り消せません。')).toBeVisible();
  }

  await openConfirmation();
  await app.screenshot('R12-confirm');
  await dialog.getByRole('button', 'キャンセル').click();
  await expect(dialog).toHaveCount(0);
  await expect(emptyButton).toBeEnabled();
  expect(readdirSync(trash).sort()).toEqual(['old-folder', 'old-link', 'old.txt']);
  expect(readFileSync(file, 'utf8')).toBe('old\n');
  expect(readFileSync(child, 'utf8')).toBe('child\n');
  expect(readlinkSync(link)).toBe(target);
  expect(readFileSync(target, 'utf8')).toBe('link target\n');

  await openConfirmation();
  await dialog.getByRole('button', 'ゴミ箱を空にする').click();
  await expect(dialog).toHaveCount(0);
  await expect(emptyButton).toBeEnabled();
  await expect(listedFile).toHaveCount(0);
  await expect(listedFolder).toHaveCount(0);
  await expect(listedLink).toHaveCount(0);
  await expect(breadcrumbs(screen)).toHaveAccessibleName(/\/PKPaneDesktopUITest\/home\/\.Trash$/);
  expect(lstatSync(trash).isDirectory()).toBe(true);
  expect(readdirSync(trash)).toEqual([]);
  expect(readFileSync(target, 'utf8')).toBe('link target\n');
  expect(readFileSync(kept, 'utf8')).toBe('outside the trash\n');

  await emptyButton.click();
  await expect(dialog.getByText('ゴミ箱は空です。')).toBeVisible();
  await dialog.getByRole('button', '閉じる').click();
  await expect(dialog).toHaveCount(0);
});
