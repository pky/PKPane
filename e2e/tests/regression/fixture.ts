import { lstatSync, mkdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, isAbsolute, join, resolve } from 'node:path';
import { test as desktopTest, type DesktopFixtures } from '@e2e-dev/desktop';
import { expect, type Screen, type TestFixtures } from 'e2e';

const fixtureRoot = join(tmpdir(), 'PKPaneDesktopUITest');
const workspaceStatePath = join(fixtureRoot, '.pkpane-ui-test-workspace.json');
export const workspaceName = 'regression-workspace';

type Pane = 'primary' | 'secondary';
export type BrowserFixtures = Pick<TestFixtures, 'app' | 'screen'> & DesktopFixtures;

function removeFixtureEntry(path: string, kind: 'directory' | 'file') {
  if (!isAbsolute(path) || dirname(path) !== fixtureRoot || resolve(path) !== path) {
    throw new Error(`フィクスチャ直下のパスではありません。${path}`);
  }
  const root = lstatSync(fixtureRoot, { throwIfNoEntry: false });
  if (!root) return;
  if (!root.isDirectory()) {
    throw new Error(`フィクスチャを実ディレクトリとして開けません。${fixtureRoot}`);
  }
  const entry = lstatSync(path, { throwIfNoEntry: false });
  if (!entry) return;
  const recursive = kind === 'directory';
  if (recursive ? !entry.isDirectory() : !entry.isFile()) {
    throw new Error(`フィクスチャの対象が想定する種類と異なります。${path}`);
  }
  rmSync(path, { recursive });
}

export function recreateFixtureDirectory(name: string) {
  const directory = join(fixtureRoot, name);
  removeFixtureEntry(directory, 'directory');
  mkdirSync(directory);
  return directory;
}

function prepareWorkspace() {
  if (!lstatSync(fixtureRoot, { throwIfNoEntry: false })) mkdirSync(fixtureRoot);

  // 設定でワーカーを1つに固定しているため、各ケースの開始時に専用領域を作り直せる。
  const workspace = join(fixtureRoot, workspaceName);
  removeFixtureEntry(workspaceStatePath, 'file');
  removeFixtureEntry(workspace, 'directory');
  mkdirSync(workspace);
  return workspace;
}

export const test = desktopTest.extend<{ workspace: string }>({
  workspace: async ({ desktop }, use) => {
    const workspace = prepareWorkspace();
    try {
      await use(workspace);
    } finally {
      const cleanupErrors: unknown[] = [];
      // 終了を先に試し、終了に失敗しても保存済みの状態を削除する。
      try {
        await desktop.closeApp();
      } catch (error) {
        cleanupErrors.push(error);
      }
      try {
        removeFixtureEntry(workspaceStatePath, 'file');
      } catch (error) {
        cleanupErrors.push(error);
      }
      if (cleanupErrors.length === 1) throw cleanupErrors[0];
      if (cleanupErrors.length > 1) {
        throw new AggregateError(cleanupErrors, 'アプリの終了とワークスペース状態の削除に失敗しました。', {
          cause: cleanupErrors[0],
        });
      }
    }
  },
});

export function fileList(screen: Screen, pane: Pane = 'primary') {
  return screen.getByTestId(pane === 'primary' ? 'provider-browser-list' : 'provider-browser-list-secondary');
}

export function breadcrumbs(screen: Screen, pane: Pane = 'primary') {
  return screen.getByTestId(
    pane === 'primary' ? 'provider-browser-breadcrumbs' : 'provider-browser-breadcrumbs-secondary',
  );
}

function fileRow(screen: Screen, name: string, pane: Pane = 'primary') {
  return fileList(screen, pane).getByRole('row').filter({ has: screen.getByText(name) });
}

export async function selectItem(screen: Screen, name: string, pane: Pane = 'primary') {
  const row = fileRow(screen, name, pane);
  await row.click();
  await expect(row).toBeSelected();
}

export async function chooseToolbarMenuItem(screen: Screen, buttonId: string, name: string) {
  const button = screen.getByTestId(buttonId);
  await button.click();
  // メニューがツールバー直下にも現れるため、開いたボタンの子に限定する。
  await button.getByRole('menu').getByRole('menuitem', name).click();
}

export async function clickToolbarButton(screen: Screen, id: string) {
  const button = screen.getByTestId(id);
  await expect(button).toBeEnabled();
  try {
    await button.click();
  } catch (error) {
    // このドライバーではツールバーの操作が反映された場合にも、このAXエラーが返る。
    // 呼び出し側で操作後の状態を検証する。操作を送り直すと二重実行になる。
    if (!(error instanceof Error)
      || !('code' in error)
      || error.code !== 'UNSUPPORTED_CAPABILITY'
      || error.message !== 'click: click: the element has no such attribute') {
      throw error;
    }
  }
}

export async function openFolder(fixtures: BrowserFixtures, name: string, pane: Pane = 'primary') {
  await fixtures.screen.getByTestId(`provider-browser-pane-${pane}`).click();
  await selectItem(fixtures.screen, name, pane);
  // 既定設定のまま、アクセシビリティで選択して「開く」のキー操作を送る。
  await fixtures.desktop.keyboard.press('ControlOrMeta+o');
}

export async function openWorkspace(fixtures: BrowserFixtures) {
  await fixtures.app.open();
  await expect(breadcrumbs(fixtures.screen)).toHaveAccessibleName(/\/PKPaneDesktopUITest$/);
  await expect(breadcrumbs(fixtures.screen, 'secondary')).toHaveAccessibleName(/\/PKPaneDesktopUITest$/);
  await openFolder(fixtures, workspaceName);
  await expect(breadcrumbs(fixtures.screen)).toHaveAccessibleName(/\/PKPaneDesktopUITest\/regression-workspace$/);
}
