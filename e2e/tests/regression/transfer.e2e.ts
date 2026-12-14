import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect } from 'e2e';
import {
  breadcrumbs, clickToolbarButton, fileList, openFolder, openWorkspace, selectItem, test, workspaceName,
  type BrowserFixtures,
} from './fixture.ts';

async function openTransferPanes(fixtures: BrowserFixtures, workspace: string, name: string, contents: string) {
  const destination = join(workspace, 'destination');
  mkdirSync(destination);
  writeFileSync(join(workspace, name), contents);

  await openWorkspace(fixtures);
  await openFolder(fixtures, workspaceName, 'secondary');
  await openFolder(fixtures, 'destination', 'secondary');
  await expect(breadcrumbs(fixtures.screen, 'secondary')).toHaveAccessibleName(/\/regression-workspace\/destination$/);
  await expect(fileList(fixtures.screen, 'secondary').getByText(name)).toHaveCount(0);
  await fixtures.screen.getByTestId('provider-browser-pane-primary').click();
  await selectItem(fixtures.screen, name);
  return { source: join(workspace, name), target: join(destination, name) };
}

test('R04 反対のペインへコピーする', async ({ app, screen, desktop, workspace }) => {
  const name = 'copy.txt';
  const contents = 'copy between panes\n';
  const { source, target } = await openTransferPanes({ app, screen, desktop }, workspace, name, contents);

  await clickToolbarButton(screen, 'arrow.right.doc.on.clipboard');

  await expect(fileList(screen, 'secondary').getByText(name)).toBeVisible();
  await expect(fileList(screen).getByText(name)).toBeVisible();
  expect(readFileSync(target, 'utf8')).toBe(contents);
  expect(readFileSync(source, 'utf8')).toBe(contents);
  await app.screenshot('R04');
});

test('R05 反対のペインへ移動する', async ({ app, screen, desktop, workspace }) => {
  const name = 'move.txt';
  const contents = 'move between panes\n';
  const { source, target } = await openTransferPanes({ app, screen, desktop }, workspace, name, contents);

  await clickToolbarButton(screen, 'arrow.right.square');

  await expect(fileList(screen, 'secondary').getByText(name)).toBeVisible();
  await expect(fileList(screen).getByText(name)).toHaveCount(0);
  expect(readFileSync(target, 'utf8')).toBe(contents);
  expect(existsSync(source)).toBe(false);
  await app.screenshot('R05');
});
